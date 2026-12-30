import 'dart:async';

import 'package:cliply/theme/app_theme.dart';
import 'package:cliply/vault/item_editor_page.dart';
import 'package:cliply/vault/item_page.dart';
import 'package:cliply/vault/vault_api.dart';
import 'package:cliply/vault/vault_controller.dart';
import 'package:cliply/vault/vault_settings_page.dart';
import 'package:cliply/vault/vault_widgets.dart';
import 'package:cliply/widgets/bottom_bar.dart';
import 'package:cliply/widgets/empty_state.dart';
import 'package:cliply/widgets/feedback.dart';
import 'package:flutter/material.dart';

class VaultListPage extends StatefulWidget {
  const VaultListPage(this.vault, {super.key});
  final VaultController vault;

  @override
  State<VaultListPage> createState() => _VaultListPageState();
}

class _VaultListPageState extends State<VaultListPage> {
  final _search = TextEditingController();
  String? _copiedId;
  Timer? _copiedTimer;

  VaultController get _vault => widget.vault;

  @override
  void initState() {
    super.initState();
    _search.addListener(() {
      unawaited(_vault.api.touch().catchError((_) {}));
      setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final notice = _vault.takeNotice();
      if (notice != null && mounted) showMessage(context, notice.text);
    });
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    _search.dispose();
    super.dispose();
  }

  // The last search, so that moving the cursor, opening the keyboard or copying
  // doesn't search a large vault again.
  List<VaultEntry>? _searched;
  String _query = '';
  List<VaultEntry> _found = const [];

  /// Titles, usernames, networks and websites, in memory only.
  List<VaultEntry> _results() {
    final entries = _vault.entries;
    final query = _search.text.trim().toLowerCase();
    if (identical(entries, _searched) && query == _query) return _found;
    final words = query.split(RegExp(r'\s+'));
    _searched = entries;
    _query = query;
    return _found = query.isEmpty
        ? entries
        : [
            for (final entry in entries)
              if (words.every(entry.searchText.contains)) entry,
          ];
  }

  Future<void> _copy(VaultEntry entry, VaultField field) async {
    final done = await copyFrom(context, _vault, entry, field);
    if (!done || !mounted) return;
    _copiedTimer?.cancel();
    setState(() => _copiedId = entry.id);
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copiedId = null);
    });
  }

  Future<void> _add() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final type = await showModalBottomSheet<VaultType>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                child: Text(
                  'New item',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              for (final (type, text) in const [
                (VaultType.login, 'Username, password, website, note'),
                (VaultType.wifi, 'Network name, password, security'),
                (VaultType.text, 'Anything else: codes, answers, notes'),
              ])
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  leading: Icon(type.icon),
                  title: Text(type.label),
                  subtitle: Text(text),
                  onTap: () => Navigator.pop(context, type),
                ),
              const SizedBox(height: Space.s),
            ],
          ),
        ),
      ),
    );
    if (type != null && mounted) {
      pushVaultPage(context, ItemEditorPage(_vault, type: type));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _vault,
    builder: (context, _) {
      final results = _results();
      final empty = _vault.entries.isEmpty;
      final theme = Theme.of(context);
      final searching = _search.text.trim().isNotEmpty;
      return Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _vault.close),
          title: const Text('Private Vault'),
          actions: [
            IconButton(
              tooltip: 'Vault settings',
              icon: const Icon(Icons.settings_outlined),
              onPressed: () =>
                  pushVaultPage(context, VaultSettingsPage(_vault)),
            ),
            const SizedBox(width: Space.xs),
          ],
        ),
        body: SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: Space.readable),
              child: CustomScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(
                      Space.l,
                      Space.xs,
                      Space.l,
                      Space.s,
                    ),
                    sliver: SliverList.list(
                      children: [
                        if (_vault.damaged > 0)
                          _damageNote()
                        else if (_vault.rebuilt)
                          const NoteBox(
                            'Part of the vault was damaged, so Cliply made '
                            'this list again from the items it could read. '
                            'Check that nothing is missing or out of date.',
                            icon: Icons.warning_amber_rounded,
                          ),
                        if (!empty) ...[
                          _searchField(),
                          const SizedBox(height: Space.m),
                          Semantics(
                            header: true,
                            child: Text(
                              searching
                                  ? '${results.length} '
                                        '${results.length == 1 ? 'result' : 'results'}'
                                  : countItems(results.length),
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (results.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: empty
                          ? const EmptyState(
                              icon: Icons.lock_outline_rounded,
                              title: 'Nothing in your vault yet',
                              description:
                                  'Add a login, Wi-Fi details or private text. '
                                  'You can also move a clip here from its menu.',
                            )
                          : EmptyState(
                              icon: Icons.search_off_rounded,
                              title: 'No results',
                              description:
                                  'Search looks at titles, usernames, networks '
                                  'and websites, not at passwords or private '
                                  'text.',
                              actions: [
                                OutlinedButton(
                                  onPressed: _search.clear,
                                  child: const Text('Clear search'),
                                ),
                              ],
                            ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        Space.l,
                        0,
                        Space.l,
                        Space.l,
                      ),
                      sliver: SliverList.separated(
                        itemCount: results.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: Space.s),
                        itemBuilder: (context, i) => _VaultCard(
                          key: ValueKey(results[i].id),
                          entry: results[i],
                          hideDetails: _vault.settings.hideDetails,
                          copied: _copiedId == results[i].id,
                          onCopy: (field) => _copy(results[i], field),
                          onOpen: () => pushVaultPage(
                            context,
                            VaultItemPage(_vault, results[i]),
                          ),
                          onEdit: () => pushVaultPage(
                            context,
                            ItemEditorPage(
                              _vault,
                              type: results[i].type,
                              entry: results[i],
                            ),
                          ),
                          onDelete: () =>
                              deleteVaultItem(context, _vault, results[i]),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        bottomNavigationBar: BottomBar(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipStrip(_vault),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: Space.l,
                  vertical: Space.s,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _add,
                        icon: const Icon(Icons.add_rounded, size: 20),
                        label: const Text('New item'),
                      ),
                    ),
                    const SizedBox(width: Space.s),
                    _lockButton(context),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  /// Only an icon with large text, like Paste on the home page.
  Widget _lockButton(BuildContext context) {
    void lock() => guardVault(context, _vault.api.lock);
    const icon = Icon(Icons.lock_outline_rounded, size: 20);
    return MediaQuery.textScalerOf(context).scale(14) <= 14 * 1.3
        ? OutlinedButton.icon(
            onPressed: lock,
            icon: icon,
            label: const Text('Lock'),
          )
        : Tooltip(
            message: 'Lock',
            child: OutlinedButton(onPressed: lock, child: icon),
          );
  }

  Widget _searchField() => VaultSearchField(controller: _search);

  Widget _damageNote() {
    final count = _vault.damaged;
    return NoteBox(
      '${countItems(count)} can’t be read because the stored data is damaged. '
      'The others are fine. A vault backup can bring '
      '${count == 1 ? 'it' : 'them'} back.',
      icon: Icons.warning_amber_rounded,
      action: Wrap(
        alignment: WrapAlignment.end,
        children: [
          TextButton(
            onPressed: () async {
              final remove = await confirm(
                context,
                title: 'Remove what can’t be read?',
                message:
                    '${countItems(count)} will be removed for good. Restore '
                    'from a vault backup first if you have one.',
                confirmLabel: 'Remove',
                destructive: true,
              );
              if (remove && mounted) {
                await guardVault(context, _vault.deleteDamaged);
              }
            },
            child: const Text('Remove'),
          ),
          TextButton(
            onPressed: () => _vault.pickBackup(RestoreMode.merge),
            child: const Text('Restore from backup'),
          ),
        ],
      ),
    );
  }
}

class VaultSearchField extends StatelessWidget {
  const VaultSearchField({super.key, required this.controller});
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) =>
      Actions(actions: noCopying, child: _field(context));

  Widget _field(BuildContext context) => TextField(
    controller: controller,
    onTapOutside: (_) => primaryFocus?.unfocus(),
    contextMenuBuilder: pasteMenu,
    textInputAction: TextInputAction.search,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    autofillHints: null,
    style: Theme.of(context).textTheme.bodyLarge,
    decoration: InputDecoration(
      hintText: 'Search vault',
      isDense: true,
      prefixIcon: const Icon(Icons.search_rounded, size: 22),
      suffixIcon: controller.text.isEmpty
          ? null
          : IconButton(
              tooltip: 'Clear search',
              icon: const Icon(Icons.close_rounded, size: 20),
              onPressed: controller.clear,
            ),
    ),
  );
}

enum _CardAction { copyUsername, edit, delete }

/// The clip card's look, for a vault item. Never shows any part of a secret.
class _VaultCard extends StatelessWidget {
  const _VaultCard({
    super.key,
    required this.entry,
    required this.hideDetails,
    required this.copied,
    required this.onCopy,
    required this.onOpen,
    required this.onEdit,
    required this.onDelete,
  });

  final VaultEntry entry;
  final bool hideDetails;
  final bool copied;
  final ValueChanged<VaultField> onCopy;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final field = entry.mainField;
    return Material(
      color: scheme.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corner.card),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: InkWell(
        onTap: onOpen,
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.l, Space.m, 0, 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 44),
                    child: Text(
                      entry.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  if (entry.detail.isNotEmpty && !hideDetails)
                    Padding(
                      padding: const EdgeInsets.only(top: 2, right: 44),
                      child: Text(
                        entry.detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  SizedBox(
                    width: double.infinity,
                    // The button moves below the type when both don't fit.
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                entry.type.icon,
                                size: 15,
                                color: scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  entry.type.label,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (field != null)
                          Padding(
                            padding: const EdgeInsets.only(right: Space.m),
                            child: FilledButton.icon(
                              onPressed: () => onCopy(field),
                              style: FilledButton.styleFrom(
                                backgroundColor: scheme.primaryContainer,
                                foregroundColor: scheme.onPrimaryContainer,
                                minimumSize: const Size(48, 36),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: Space.m,
                                ),
                                tapTargetSize: MaterialTapTargetSize.padded,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              icon: Icon(
                                copied
                                    ? Icons.check_rounded
                                    : Icons.copy_rounded,
                                size: 16,
                              ),
                              label: Text(
                                copied
                                    ? 'Copied'
                                    : 'Copy ${fieldLabel(field, entry.type).toLowerCase()}',
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Positioned(top: 0, right: 0, child: _menu(scheme)),
          ],
        ),
      ),
    );
  }

  Widget _menu(ColorScheme scheme) {
    PopupMenuItem<_CardAction> item(
      _CardAction action,
      IconData icon,
      String label, {
      Color? color,
    }) => PopupMenuItem(
      value: action,
      child: Row(
        children: [
          Icon(icon, size: 20, color: color ?? scheme.onSurfaceVariant),
          const SizedBox(width: 12),
          Flexible(
            child: Text(label, style: TextStyle(color: color)),
          ),
        ],
      ),
    );
    return PopupMenuButton<_CardAction>(
      tooltip: 'More actions',
      icon: Icon(Icons.more_vert_rounded, color: scheme.onSurfaceVariant),
      iconSize: 20,
      onSelected: (action) => switch (action) {
        _CardAction.copyUsername => onCopy(VaultField.username),
        _CardAction.edit => onEdit(),
        _CardAction.delete => onDelete(),
      },
      itemBuilder: (_) => [
        if (entry.present.contains(VaultField.username) &&
            entry.mainField != VaultField.username)
          item(
            _CardAction.copyUsername,
            Icons.person_outline_rounded,
            'Copy username',
          ),
        item(_CardAction.edit, Icons.edit_outlined, 'Edit'),
        item(
          _CardAction.delete,
          Icons.delete_outline_rounded,
          'Delete',
          color: scheme.error,
        ),
      ],
    );
  }
}

/// Copies, and explains once per copy what happens to the clipboard if it is
/// never cleared. Returns false if nothing was copied or the vault locked.
Future<bool> copyFrom(
  BuildContext context,
  VaultController vault,
  VaultEntry entry,
  VaultField field, {
  bool lock = false,
}) async {
  var locked = false;
  final done = await guardVault(
    context,
    () async => locked = await vault.copy(entry, field, lock: lock),
  );
  if (!done || locked) return false;
  if (vault.settings.clear == 0 && context.mounted) {
    showMessage(
      context,
      '${fieldLabel(field, entry.type)} copied. Cliply won’t clear it.',
    );
  }
  return true;
}

/// There is no Undo here, because it would keep the item readable in memory.
Future<bool> deleteVaultItem(
  BuildContext context,
  VaultController vault,
  VaultEntry entry,
) async {
  final sure = await confirm(
    context,
    title: 'Delete “${entry.title}”?',
    message: 'It will be removed from your vault. This can’t be undone.',
    confirmLabel: 'Delete',
    destructive: true,
  );
  if (!sure || !context.mounted) return false;
  final done = await guardVault(context, () => vault.delete(entry.id));
  if (done && context.mounted) showMessage(context, 'Item deleted');
  return done;
}
