import 'dart:async';

import 'package:cliply/theme/app_theme.dart';
import 'package:cliply/vault/item_editor_page.dart';
import 'package:cliply/vault/list_page.dart';
import 'package:cliply/vault/vault_api.dart';
import 'package:cliply/vault/vault_controller.dart';
import 'package:cliply/vault/vault_widgets.dart';
import 'package:cliply/widgets/bottom_bar.dart';
import 'package:cliply/widgets/feedback.dart';
import 'package:flutter/material.dart';

class VaultItemPage extends StatefulWidget {
  const VaultItemPage(this.vault, this.entry, {super.key});
  final VaultController vault;
  final VaultEntry entry;

  @override
  State<VaultItemPage> createState() => _VaultItemPageState();
}

class _VaultItemPageState extends State<VaultItemPage> {
  late VaultEntry _entry = widget.entry;

  /// Only the values that aren't secret.
  VaultFields _shown = const {};
  String? _error;

  VaultController get _vault => widget.vault;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final shown = await _vault.api.view(_entry.id);
      if (mounted) setState(() => (_shown = shown, _error = null));
    } on VaultFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _edit() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            ItemEditorPage(_vault, type: _entry.type, entry: _entry),
      ),
    );
    if (!mounted) return;
    for (final entry in _vault.entries) {
      if (entry.id == _entry.id) setState(() => _entry = entry);
    }
    await _load();
  }

  Future<void> _delete() async {
    final navigator = Navigator.of(context);
    if (await deleteVaultItem(context, _vault, _entry)) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final main = _entry.mainField;
    final theme = Theme.of(context);
    const order = [
      VaultField.username,
      VaultField.network,
      VaultField.password,
      VaultField.text,
      VaultField.security,
      VaultField.website,
      VaultField.note,
    ];
    const secret = {VaultField.password, VaultField.text, VaultField.note};
    final hasSecret = _entry.present.any(secret.contains);
    final tapped =
        _vault.settings.tapToReveal ||
        MediaQuery.accessibleNavigationOf(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(_entry.title, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Edit',
            icon: const Icon(Icons.edit_outlined),
            onPressed: _edit,
          ),
          IconButton(
            tooltip: 'Delete',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: _delete,
          ),
          const SizedBox(width: Space.xs),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: Space.readable),
            child: ListView(
              padding: const EdgeInsets.all(Space.l),
              children: [
                if (_error != null)
                  NoteBox(_error!, icon: Icons.warning_amber_rounded),
                // The bar above has room for a short title only.
                if (_entry.title.length > 24)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.m),
                    child: Text(
                      _entry.title,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                GroupCard(
                  children: [
                    for (final field in order)
                      if (_entry.present.contains(field))
                        secret.contains(field)
                            ? SecretRow(
                                vault: _vault,
                                entry: _entry,
                                field: field,
                                tapToReveal: tapped,
                                onCopy: () =>
                                    copyFrom(context, _vault, _entry, field),
                              )
                            : _ValueRow(
                                label: fieldLabel(field, _entry.type),
                                value: Text(
                                  _shown[field] ?? '',
                                  style: theme.textTheme.bodyLarge,
                                ),
                                actions: [_copyButton(field)],
                              ),
                  ],
                ),
                if (hasSecret)
                  Text(
                    MediaQuery.accessibleNavigationOf(context)
                        ? 'A value you show is read aloud. Use headphones if '
                              'others could hear it.'
                        : tapped
                        ? 'Tap the eye to see a value for 10 seconds.'
                        : 'Press and hold the eye to see a value.',
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: BottomBar(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipStrip(_vault),
            if (main != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: Space.l,
                  vertical: Space.s,
                ),
                child: FilledButton.icon(
                  onPressed: () =>
                      copyFrom(context, _vault, _entry, main, lock: true),
                  icon: const Icon(Icons.lock_outline_rounded, size: 20),
                  label: Text(
                    'Copy ${fieldLabel(main, _entry.type).toLowerCase()} and '
                    'lock',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _copyButton(VaultField field) => IconButton(
    tooltip: 'Copy ${fieldLabel(field, _entry.type).toLowerCase()}',
    icon: const Icon(Icons.copy_rounded, size: 20),
    onPressed: () => copyFrom(context, _vault, _entry, field),
  );
}

class _ValueRow extends StatelessWidget {
  const _ValueRow({
    required this.label,
    required this.value,
    required this.actions,
  });
  final String label;
  final Widget value;
  final List<Widget> actions;

  @override
  // A container, so that a screen reader doesn't read all rows as one.
  Widget build(BuildContext context) => Semantics(
    container: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.xs, Space.s),
      child: Row(
        // The buttons stay under the finger however long the value gets.
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 2),
                value,
              ],
            ),
          ),
          ...actions,
        ],
      ),
    ),
  );
}

/// A hidden value. It is asked for only when it is to be shown, and dropped as
/// soon as the finger lifts, the gesture is interrupted, ten seconds pass, or
/// anything covers Cliply.
class SecretRow extends StatefulWidget {
  const SecretRow({
    super.key,
    required this.vault,
    required this.entry,
    required this.field,
    required this.tapToReveal,
    required this.onCopy,
  });

  final VaultController vault;
  final VaultEntry entry;
  final VaultField field;

  /// For people who can't hold a button, or who use a screen reader.
  final bool tapToReveal;
  final VoidCallback onCopy;

  @override
  State<SecretRow> createState() => _SecretRowState();
}

class _SecretRowState extends State<SecretRow> {
  static const _shownFor = Duration(seconds: 10);
  late final AppLifecycleListener _lifecycle;
  final _eye = GlobalKey();
  Timer? _timer;
  bool _wanted = false;
  String? _value;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: _hide);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _show() async {
    _wanted = true;
    try {
      final value = await widget.vault.api.reveal(
        widget.entry.id,
        widget.field,
      );
      // Released while it was being decrypted: never shown at all.
      if (mounted && _wanted) setState(() => _value = value);
    } on VaultFailure catch (e) {
      _hide();
      if (mounted && e.code != 'locked') showError(context, e.message);
    }
  }

  void _hide() {
    _wanted = false;
    _timer?.cancel();
    if (_value != null && mounted) setState(() => _value = null);
  }

  void _toggle() {
    if (_wanted) return _hide();
    _show();
    _timer?.cancel();
    _timer = Timer(_shownFor, _hide);
  }

  void _onMove(PointerMoveEvent event) {
    final box = _eye.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !_wanted) return;
    final at = box.globalToLocal(event.position);
    if (!(Offset.zero & box.size).inflate(24).contains(at)) _hide();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final name = fieldLabel(widget.field, widget.entry.type).toLowerCase();
    final value = _value;
    final icon = Icon(
      value == null ? Icons.visibility_off_outlined : Icons.visibility_outlined,
      size: 20,
      color: value == null ? scheme.onSurfaceVariant : scheme.primary,
    );
    return _ValueRow(
      label: fieldLabel(widget.field, widget.entry.type),
      value: Semantics(
        liveRegion: value != null,
        label: value ?? 'Hidden',
        child: ExcludeSemantics(
          child: Text(
            value ?? '••••••••••',
            // Hidden, it is always one line, however large the text.
            maxLines: value == null ? 1 : null,
            overflow: value == null ? TextOverflow.clip : null,
            style: value == null || widget.field == VaultField.note
                ? theme.textTheme.bodyLarge
                : AppTheme.mono.copyWith(
                    fontSize: 16,
                    height: 1.5,
                    color: scheme.onSurface,
                  ),
          ),
        ),
      ),
      actions: [
        if (widget.tapToReveal)
          IconButton(
            tooltip: value == null ? 'Show $name' : 'Hide $name',
            icon: icon,
            style: value == null
                ? null
                : IconButton.styleFrom(
                    backgroundColor: scheme.primaryContainer,
                  ),
            onPressed: _toggle,
          )
        else
          Semantics(
            container: true,
            button: true,
            label: value == null ? 'Show $name for 10 seconds' : 'Hide $name',
            onTap: _toggle,
            child: Listener(
              onPointerDown: (_) => _show(),
              onPointerUp: (_) => _hide(),
              onPointerCancel: (_) => _hide(),
              onPointerMove: _onMove,
              child: Container(
                key: _eye,
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: value == null ? null : scheme.primaryContainer,
                ),
                child: icon,
              ),
            ),
          ),
        IconButton(
          tooltip: 'Copy $name',
          icon: const Icon(Icons.copy_rounded, size: 20),
          onPressed: widget.onCopy,
        ),
      ],
    );
  }
}
