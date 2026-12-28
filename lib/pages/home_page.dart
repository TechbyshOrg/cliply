import 'dart:math' as math;

import 'package:cliply/data/app_prefs.dart';
import 'package:cliply/data/clip_store.dart';
import 'package:cliply/logic/clip_query.dart';
import 'package:cliply/logic/clip_text.dart';
import 'package:cliply/models/clip_type.dart';
import 'package:cliply/models/item.dart';
import 'package:cliply/pages/clip_editor_page.dart';
import 'package:cliply/pages/settings_page.dart';
import 'package:cliply/pages/use_template_page.dart';
import 'package:cliply/platform/platform_bridge.dart';
import 'package:cliply/widgets/clip_card.dart';
import 'package:cliply/widgets/cliply_logo.dart';
import 'package:cliply/widgets/empty_state.dart';
import 'package:cliply/widgets/feedback.dart';
import 'package:cliply/widgets/filter_chips_bar.dart';
import 'package:flutter/material.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.store,
    required this.prefs,
    required this.platform,
  });

  final ClipStore store;
  final AppPrefs prefs;
  final PlatformBridge platform;

  @override
  State<HomePage> createState() => _HomePageState();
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
  final List<SharedText> _shares = [];
  bool _handlingShares = false;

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
    final result = await Navigator.of(context).push(
      MaterialPageRoute<EditorResult>(
        builder: (_) => ClipEditorPage(
          key: key,
          store: _store,
          prefs: widget.prefs,
          platform: widget.platform,
          item: item,
          draft: draft,
          isIncomingShare: isIncomingShare,
        ),
      ),
    );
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
    final shared = await widget.platform.takeSharedText();
    if (shared == null || !mounted) return;
    if (shared.text == null) {
      showError(context, shared.error ?? 'There was no text to save.');
      return;
    }
    _shares.add(shared);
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
          await widget.prefs.saveDraft(null);
          if (!mounted) return;
        }
        if (_editor != null && mounted) {
          Navigator.of(context).popUntil((route) => route.isFirst);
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
    final text = await readClipboard(context);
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
    final short = label.length > 40 ? '${safeTruncate(label, 40)}…' : label;
    showMessage(
      context,
      'Deleted “$short”',
      duration: const Duration(seconds: 8),
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => _change(() => _store.restore(deleted)),
      ),
    );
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
    // On short screens (landscape phones) the search and filters scroll away.
    final compact = MediaQuery.sizeOf(context).height < 480;
    final header = KeyedSubtree(key: _headerKey, child: _buildHeader());

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CliplyLogo(height: 26),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                'Cliply',
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                ),
              ),
            ),
          ],
        ),
        actions: [
          if (!_store.isEmpty) ...[
            IconButton(
              tooltip: 'Sort',
              icon: const Icon(Icons.sort_rounded),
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
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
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
                                ? 'Others'
                                : _query.trim().isNotEmpty
                                ? 'Results'
                                : _filter == ClipFilter.all
                                ? 'All clips'
                                : _filter.label,
                            view.others,
                            constraints.maxWidth,
                          ),
                        // Keeps the last card clear of the floating button.
                        const SliverToBoxAdapter(child: SizedBox(height: 96)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      // The empty screen has its own, more descriptive buttons.
      floatingActionButton: _store.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: _openEditor,
              icon: const Icon(Icons.add_rounded),
              label: const Text('New clip'),
            ),
    );
  }

  Widget _buildHeader() {
    if (_store.isEmpty) return const SizedBox.shrink();
    return Column(
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 752),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: TextField(
                controller: _search,
                textInputAction: TextInputAction.search,
                autocorrect: false,
                decoration: InputDecoration(
                  hintText: 'Search clips',
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: _search.clear,
                        ),
                ),
              ),
            ),
          ),
        ),
        FilterChipsBar(active: _filter, onChanged: _setFilter),
      ],
    );
  }

  List<Widget> _section(String title, List<Item> items, double width) {
    final theme = Theme.of(context);
    final side = math.max(
      16.0,
      (width - (widget.prefs.isGrid ? 1100 : 720)) / 2,
    );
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

    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(side, 12, side, 8),
        sliver: SliverToBoxAdapter(
          child: Semantics(
            header: true,
            child: Text(
              '$title · ${items.length}',
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: side),
        sliver: widget.prefs.isGrid
            ? SliverGrid(
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  // Fewer, wider columns as the text gets larger.
                  maxCrossAxisExtent: 220 * math.max(1, textScale),
                  mainAxisExtent: 116 + 106 * textScale,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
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
                    padding: const EdgeInsets.only(bottom: 12),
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
        icon: Icons.content_paste_go_rounded,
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
