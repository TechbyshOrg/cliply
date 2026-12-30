import 'dart:math' as math;

import 'package:cliply/data/app_prefs.dart';
import 'package:cliply/data/clip_store.dart';
import 'package:cliply/data/draft_store.dart';
import 'package:cliply/logic/clip_query.dart';
import 'package:cliply/logic/clip_text.dart';
import 'package:cliply/models/clip_type.dart';
import 'package:cliply/models/item.dart';
import 'package:cliply/pages/clip_editor_page.dart';
import 'package:cliply/pages/settings_page.dart';
import 'package:cliply/pages/use_template_page.dart';
import 'package:cliply/platform/platform_bridge.dart';
import 'package:cliply/theme/app_theme.dart';
import 'package:cliply/vault/vault_entry_point.dart';
import 'package:cliply/widgets/bottom_bar.dart';
import 'package:cliply/widgets/clip_card.dart';
import 'package:cliply/widgets/cliply_logo.dart';
import 'package:cliply/widgets/empty_state.dart';
import 'package:cliply/widgets/feedback.dart';
import 'package:cliply/widgets/filter_bar.dart';
import 'package:flutter/material.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.store,
    required this.prefs,
    required this.platform,
    required this.vault,
  });

  final ClipStore store;
  final AppPrefs prefs;
  final PlatformBridge platform;
  final VaultController vault;

  @override
  State<HomePage> createState() => _HomePageState();
}

/// Leaves the logo to stand alone when large text doesn't fit beside the
/// actions, instead of cutting the name off.
class _AppName extends StatelessWidget {
  const _AppName();

  @override
  Widget build(BuildContext context) {
    const name = 'Cliply';
    const gap = 10.0;
    final style = Theme.of(context).textTheme.titleLarge;
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: name, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final fits = painter.width + gap <= constraints.maxWidth;
        painter.dispose();
        return fits
            ? Padding(
                padding: const EdgeInsets.only(left: gap),
                child: Text(name, style: style, softWrap: false),
              )
            : Semantics(label: name, child: const SizedBox(height: 24));
      },
    );
  }
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final TextEditingController _search = TextEditingController();
  final ValueNotifier<Object?> _openCard = ValueNotifier(null);
  final GlobalKey _headerKey = GlobalKey();

  ClipFilter _filter = ClipFilter.all;
  String _query = '';

  /// Result of the current query; cleared whenever its inputs change.
  ClipView? _view;

  GlobalKey<ClipEditorPageState>? _editor;
  Route<EditorResult>? _editorRoute;
  final List<SharedText> _shares = [];
  bool _handlingShares = false;

  /// Clips the message on screen can bring back, oldest first.
  List<DeletedClip> _undoable = const [];

  ClipStore get _store => widget.store;

  @override
  void initState() {
    super.initState();
    _store.addListener(_refresh);
    widget.prefs.addListener(_refresh);
    _search.addListener(_onSearchChanged);
    WidgetsBinding.instance.addObserver(this);
    widget.platform.onShareReceived = _receiveShare;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _restoreDraft();
      _receiveShare();
    });
  }

  @override
  void dispose() {
    widget.platform.onShareReceived = null;
    WidgetsBinding.instance.removeObserver(this);
    _store.removeListener(_refresh);
    widget.prefs.removeListener(_refresh);
    _search.dispose();
    _openCard.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // "Today" and "Recent" may have moved on while the app was away.
    if (state == AppLifecycleState.resumed) _refresh();
  }

  void _refresh() {
    if (!mounted) return;
    _openCard.value = null;
    setState(() => _view = null);
  }

  void _onSearchChanged() {
    if (_search.text == _query) return; // Only the cursor moved.
    _query = _search.text;
    _refresh();
  }

  void _setFilter(ClipFilter filter) {
    _filter = filter;
    _refresh();
  }

  // Editor, drafts and incoming shares

  Future<void> _openEditor({
    Item? item,
    ClipDraft? draft,
    bool isIncomingShare = false,
  }) async {
    _openCard.value = null;
    FocusManager.instance.primaryFocus?.unfocus();
    final key = GlobalKey<ClipEditorPageState>();
    _editor = key;
    final route = _editorRoute = MaterialPageRoute<EditorResult>(
      builder: (_) => ClipEditorPage(
        key: key,
        store: _store,
        prefs: widget.prefs,
        platform: widget.platform,
        item: item,
        draft: draft,
        isIncomingShare: isIncomingShare,
      ),
    );
    final result = await Navigator.of(context).push(route);
    if (_editor == key) _editor = null;
    if (!mounted) return;
    final message = result?.message;
    if (message != null) showMessage(context, message);
    final existing = result?.openExisting;
    if (existing != null) {
      _openEditor(item: existing);
    }
    _openNextShare();
  }

  void _restoreDraft() {
    final draft = widget.prefs.draft;
    if (draft == null) return;
    final key = draft.clipKey;
    _openEditor(item: key == null ? null : _store.byKey(key), draft: draft);
    showMessage(
      context,
      'Restored your unsaved clip',
      duration: const Duration(seconds: 4),
    );
  }

  Future<void> _receiveShare() async {
    // Android has already locked it; shared text must never open on top of it.
    widget.vault.dismiss();
    // More than one can arrive while the app is still starting.
    while (true) {
      final shared = await widget.platform.takeSharedText();
      if (!mounted) return;
      if (shared == null) break;
      if (shared.text == null) {
        showError(context, shared.error ?? 'There was no text to save.');
      } else {
        _shares.add(shared);
      }
    }
    await _openNextShare();
  }

  /// Opens waiting shares one at a time without ever dropping unsaved work.
  Future<void> _openNextShare() async {
    if (_handlingShares) return;
    _handlingShares = true;
    try {
      while (_shares.isNotEmpty && mounted) {
        if (_editor != null && _editor!.currentState == null) {
          // Just pushed (a restored draft, say): wait to learn if it is unsaved.
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted) return;
        }
        if (_editor?.currentState?.isDirty ?? false) {
          if (!mounted) return;
          final replace = await confirm(
            context,
            title: 'You have an unsaved clip open',
            message:
                'Finish it first and the shared text will open afterwards, or '
                'discard it and open the shared text now.',
            cancelLabel: 'Finish first',
            confirmLabel: 'Discard and open',
            destructive: true,
          );
          if (!replace || !mounted) return; // Resumes when the editor closes.
        }
        if (!mounted) return;
        _editor?.currentState?.dropDraft();
        final open = _editor == null ? null : _editorRoute;
        if (open != null && open.isActive) {
          // Only the editor and its dialogs: a half-filled template may be
          // waiting underneath.
          Navigator.of(context)
            ..popUntil((route) => route == open)
            ..pop();
        }
        final shared = _shares.removeAt(0);
        final subject = shared.subject?.replaceAll(RegExp(r'\s+'), ' ').trim();
        _openEditor(
          isIncomingShare: true,
          draft: ClipDraft(
            title: subject ?? '',
            content: shared.text!,
            type: ClipType.text.key,
            isPinned: false,
            isFavorite: false,
          ),
        );
        // Let the new editor build, so the next share sees its content.
        await WidgetsBinding.instance.endOfFrame;
      }
    } finally {
      _handlingShares = false;
    }
  }

  Future<void> _pasteNewClip() async {
    final text = await readClipboard(
      context,
      onSaveToVault: () => openVault(context, widget.vault, pasteIntoNew: true),
    );
    if (text == null || !mounted) return;
    await _openEditor(
      isIncomingShare: true,
      draft: ClipDraft(
        title: '',
        content: text,
        type: ClipType.text.key,
        isPinned: false,
        isFavorite: false,
      ),
    );
  }

  // Clip actions

  /// Works from the storage key, not the card's snapshot, so rapid repeated taps
  /// always act on the current state of the right clip.
  void _onAction(Object? key, ClipAction action) {
    final item = _store.byKey(key);
    if (item == null) return;
    switch (action) {
      case ClipAction.copy:
        copyText(context, item.content);
      case ClipAction.use:
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                UseTemplatePage(item: item, platform: widget.platform),
          ),
        );
      case ClipAction.openLink:
        _openLink(item);
      case ClipAction.edit:
        _openEditor(item: item);
      case ClipAction.share:
        guardPlatform(context, () => widget.platform.shareText(item.content));
      case ClipAction.pin:
        _change(() => _store.update(key, isPinned: !item.pinned));
      case ClipAction.favorite:
        _change(() => _store.update(key, isFavorite: !item.favorite));
      case ClipAction.moveToVault:
        _moveToVault(key, item);
      case ClipAction.delete:
        _delete(key, item);
    }
  }

  void _openLink(Item item) {
    final uri = parseWebLink(item.content);
    if (uri == null) {
      showError(context, 'This isn’t a web link Cliply can open.');
      return;
    }
    guardPlatform(context, () => widget.platform.openLink(uri));
  }

  Future<bool> _change(Future<void> Function() write) async {
    try {
      await write();
      return true;
    } catch (_) {
      if (mounted) {
        showError(context, 'Couldn’t save that change. Please try again.');
      }
      return false;
    }
  }

  /// The vault makes its own copy first and only then calls back to remove the
  /// clip, which it can do only if the clip hasn't changed.
  Future<void> _moveToVault(Object? key, Item item) => openVault(
    context,
    widget.vault,
    import: VaultImport(
      title: item.title,
      text: item.content,
      removeSource: () => _store.purge(key, item.content),
    ),
  );

  Future<void> _delete(Object? key, Item item) async {
    final label = displayLabel(item);
    final confirmed = await confirm(
      context,
      title: 'Delete clip?',
      message: '“$label” will be deleted from this device.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    late final DeletedClip deleted;
    final done = await _change(() async => deleted = await _store.delete(key));
    if (!done || !mounted) return;
    // Deleting again while Undo is on screen adds to it, so the button always
    // covers everything its message describes.
    final batch = _undoable = [..._undoable, deleted];
    final short = label.length > 40 ? '${safeTruncate(label, 40)}…' : label;
    final message = showMessage(
      context,
      batch.length == 1 ? 'Deleted “$short”' : 'Deleted ${batch.length} clips',
      duration: const Duration(seconds: 8),
      action: SnackBarAction(
        label: batch.length == 1 ? 'Undo' : 'Undo all',
        onPressed: () => _change(() async {
          _undoable = const [];
          for (final clip in batch.reversed) {
            await _store.restore(clip);
          }
        }),
      ),
    );
    await message.closed;
    if (identical(_undoable, batch)) _undoable = const [];
  }

  // Layout

  @override
  Widget build(BuildContext context) {
    final prefs = widget.prefs;
    final view = _view ??= queryClips(
      _store.items,
      filter: _filter,
      sort: prefs.sort,
      search: _query,
      now: DateTime.now(),
    );
    final size = MediaQuery.sizeOf(context);
    // On short screens (landscape phones) the search and filters scroll away.
    final compact = size.height < 480;
    // Wide or short screens have room for "New clip" at the top. Otherwise it
    // gets its own strip at the bottom, where it can never cover a card.
    final createOnTop = compact || size.width >= 600;
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    final header = KeyedSubtree(key: _headerKey, child: _buildHeader());

    return Scaffold(
      appBar: AppBar(
        titleSpacing: Space.l,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CliplyLogo(height: 24),
            const Flexible(child: _AppName()),
          ],
        ),
        actions: [
          if (prefs.showVault)
            IconButton(
              tooltip: 'Private Vault',
              icon: const Icon(Icons.lock_outline_rounded),
              onPressed: () => openVault(context, widget.vault),
            ),
          if (!_store.isEmpty) ...[
            if (createOnTop) ...[
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(48, 40),
                  tapTargetSize: MaterialTapTargetSize.padded,
                ),
                onPressed: _openEditor,
                icon: const Icon(Icons.add_rounded, size: 20),
                label: const Text('New clip'),
              ),
              const SizedBox(width: Space.s),
            ],
            IconButton(
              tooltip: 'Sort',
              icon: const Icon(Icons.swap_vert_rounded),
              onPressed: () => chooseSort(context, prefs),
            ),
            IconButton(
              tooltip: prefs.isGrid ? 'Show as list' : 'Show as grid',
              icon: Icon(
                prefs.isGrid
                    ? Icons.view_agenda_outlined
                    : Icons.grid_view_rounded,
              ),
              onPressed: () => prefs.setGrid(!prefs.isGrid),
            ),
          ],
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SettingsPage(
                  store: _store,
                  prefs: prefs,
                  platform: widget.platform,
                  vault: widget.vault,
                ),
              ),
            ),
          ),
          const SizedBox(width: Space.xs),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (!compact) header,
            Expanded(
              child: NotificationListener<ScrollStartNotification>(
                onNotification: (notification) {
                  if (notification.metrics.axis == Axis.vertical) {
                    _openCard.value = null;
                  }
                  return false;
                },
                child: LayoutBuilder(
                  builder: (context, constraints) => CustomScrollView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    slivers: [
                      if (compact) SliverToBoxAdapter(child: header),
                      if (view.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: _buildEmpty(),
                        )
                      else ...[
                        if (view.pinned.isNotEmpty)
                          ..._section(
                            'Pinned',
                            view.pinned,
                            constraints.maxWidth,
                          ),
                        if (view.others.isNotEmpty)
                          ..._section(
                            view.pinned.isNotEmpty
                                ? _query.trim().isEmpty
                                      ? 'More clips'
                                      : 'More results'
                                : _query.trim().isNotEmpty
                                ? 'Results'
                                : _filter == ClipFilter.all
                                ? 'All clips'
                                : _filter.label,
                            view.others,
                            constraints.maxWidth,
                          ),
                        SliverToBoxAdapter(
                          child: SizedBox(
                            height:
                                Space.s +
                                (createOnTop
                                    ? MediaQuery.viewPaddingOf(context).bottom
                                    : 0),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      // The empty screen has its own, more descriptive buttons, and while
      // searching the space is better spent on results.
      bottomNavigationBar: _store.isEmpty || createOnTop || typing
          ? null
          : BottomBar(child: _buildCreateBar()),
    );
  }

  Widget _buildCreateBar() {
    final roomy = MediaQuery.textScalerOf(context).scale(14) <= 14 * 1.3;
    const pasteIcon = Icon(Icons.content_paste_rounded, size: 20);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.l,
        vertical: Space.s,
      ),
      child: Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: _openEditor,
              icon: const Icon(Icons.add_rounded, size: 20),
              label: const Text('New clip'),
            ),
          ),
          const SizedBox(width: Space.s),
          Tooltip(
            message: 'New clip from the clipboard',
            child: roomy
                ? OutlinedButton.icon(
                    onPressed: _pasteNewClip,
                    icon: pasteIcon,
                    label: const Text('Paste'),
                  )
                : OutlinedButton(onPressed: _pasteNewClip, child: pasteIcon),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    if (_store.isEmpty) return const SizedBox.shrink();
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth:
              (widget.prefs.isGrid ? _gridWidth : Space.readable) + 2 * Space.l,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.l, Space.xs, Space.l, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _search,
                // Or the keyboard returns after every menu, dialog and page.
                onTapOutside: (_) => primaryFocus?.unfocus(),
                textInputAction: TextInputAction.search,
                autocorrect: false,
                style: Theme.of(context).textTheme.bodyLarge,
                decoration: InputDecoration(
                  hintText: 'Search clips',
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded, size: 22),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.close_rounded, size: 20),
                          onPressed: _search.clear,
                        ),
                ),
              ),
              const SizedBox(height: 2),
              FilterBar(active: _filter, onChanged: _setFilter),
            ],
          ),
        ),
      ),
    );
  }

  static const double _gridWidth = 1100;

  List<Widget> _section(String title, List<Item> items, double width) {
    final theme = Theme.of(context);
    final wantsGrid = widget.prefs.isGrid;
    final side = math.max(
      Space.l,
      (width - (wantsGrid ? _gridWidth : Space.readable)) / 2,
    );
    const gap = Space.s;
    // Fewer, wider columns as the text gets larger. When only one fits, the
    // list card shows the same clip better.
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final minColumn = (width < 600 ? 150 : 210) * math.max(1, textScale);
    final columns = wantsGrid
        ? math.max(1, (width - 2 * side + gap) ~/ (minColumn + gap))
        : 1;

    final showLength = widget.prefs.sort == SortOption.charCountDesc;
    Widget card(Item item, {required bool isGrid}) => ClipCard(
      key: ValueKey(_store.keyOf(item)),
      item: item,
      clipKey: _store.keyOf(item),
      isGrid: isGrid,
      showLength: showLength,
      openCard: _openCard,
      onAction: _onAction,
    );
    final indexes = {
      for (final (i, item) in items.indexed) _store.keyOf(item): i,
    };
    int? findIndex(Key key) => key is ValueKey ? indexes[key.value] : null;

    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(side, Space.s, side, Space.s),
        sliver: SliverToBoxAdapter(
          child: Semantics(
            header: true,
            child: Text(
              '$title · ${items.length}',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(side, 0, side, gap),
        sliver: columns > 1
            ? SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  // Room for a two-line title and three lines of content.
                  mainAxisExtent: 66 + 104 * textScale,
                  mainAxisSpacing: gap,
                  crossAxisSpacing: gap,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, i) => card(items[i], isGrid: true),
                  childCount: items.length,
                  findChildIndexCallback: findIndex,
                ),
              )
            : SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, i) => Padding(
                    key: ValueKey(_store.keyOf(items[i])),
                    padding: const EdgeInsets.only(bottom: gap),
                    child: card(items[i], isGrid: false),
                  ),
                  childCount: items.length,
                  findChildIndexCallback: findIndex,
                ),
              ),
      ),
    ];
  }

  Widget _buildEmpty() {
    final newClip = FilledButton.icon(
      onPressed: _openEditor,
      icon: const Icon(Icons.add_rounded, size: 20),
      label: const Text('New clip'),
    );
    if (_store.isEmpty) {
      return EmptyState(
        title: 'Save it once, reuse it anytime',
        description:
            'Keep replies, links, code and templates here, then copy them with '
            'one tap. You can also share text to Cliply from other apps.',
        actions: [
          newClip,
          OutlinedButton.icon(
            onPressed: _pasteNewClip,
            icon: const Icon(Icons.content_paste_rounded, size: 20),
            label: const Text('Paste from clipboard'),
          ),
        ],
      );
    }
    final query = _query.trim();
    if (query.isNotEmpty) {
      final filtered = _filter != ClipFilter.all;
      final shown = query.length > 60 ? '${safeTruncate(query, 60)}…' : query;
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: 'No results for “$shown”',
        description: filtered
            ? 'Only searching in ${_filter.label}.'
            : 'Check the spelling or try fewer words.',
        actions: [
          if (filtered)
            FilledButton(
              onPressed: () => _setFilter(ClipFilter.all),
              child: const Text('Search all clips'),
            ),
          OutlinedButton(
            onPressed: _search.clear,
            child: const Text('Clear search'),
          ),
        ],
      );
    }
    final (icon, title, description) = switch (_filter) {
      ClipFilter.favorites => (
        Icons.star_outline_rounded,
        'No favorites yet',
        'Open a clip’s menu and choose “Add to favorites”.',
      ),
      ClipFilter.links => (
        ClipType.link.icon,
        'No links yet',
        'Web addresses you save are recognised automatically.',
      ),
      ClipFilter.code => (
        ClipType.code.icon,
        'No code yet',
        'Choose Code when saving to keep commands and snippets exactly as '
            'written.',
      ),
      ClipFilter.templates => (
        ClipType.template.icon,
        'No templates yet',
        'Templates are texts with blanks, like “Hi {{name}}”. You fill in the '
            'blanks each time.',
      ),
      ClipFilter.recent => (
        Icons.schedule_rounded,
        'Nothing recent',
        'Clips you’ve added or edited in the last two days appear here.',
      ),
      ClipFilter.text || ClipFilter.all => (
        ClipType.text.icon,
        'No text clips yet',
        'Plain text you save appears here.',
      ),
    };
    return EmptyState(icon: icon, title: title, description: description);
  }
}
