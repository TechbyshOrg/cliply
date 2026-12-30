import 'dart:async';

import 'package:cliply/theme/app_theme.dart';
import 'package:cliply/vault/vault_api.dart';
import 'package:cliply/vault/vault_controller.dart';
import 'package:cliply/vault/vault_widgets.dart';
import 'package:cliply/widgets/feedback.dart';
import 'package:cliply/widgets/option_sheet.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const Map<VaultType, List<(VaultField, String?, int)>> _forms = {
  VaultType.login: [
    (VaultField.title, null, 200),
    (VaultField.username, 'Optional', 500),
    (VaultField.password, null, 1000),
    (VaultField.website, 'Optional', 2000),
    (VaultField.note, 'Optional', 20000),
  ],
  VaultType.wifi: [
    (VaultField.title, null, 200),
    (VaultField.network, null, 200),
    (VaultField.password, null, 1000),
  ],
  VaultType.text: [
    (VaultField.title, null, 200),
    (VaultField.text, null, 100000),
  ],
};

const _security = ['WPA2 or WPA3', 'WEP', 'None'];

/// Creates or edits an item. Unsaved changes are kept as an encrypted draft
/// inside the vault, so leaving Cliply to look something up doesn't lose them.
class ItemEditorPage extends StatefulWidget {
  const ItemEditorPage(
    this.vault, {
    super.key,
    required this.type,
    this.entry,
    this.draft,
    this.paste = false,
  });

  final VaultController vault;
  final VaultType type;
  final VaultEntry? entry;
  final VaultDraft? draft;

  /// Starts with the text on the clipboard.
  final bool paste;

  @override
  State<ItemEditorPage> createState() => _ItemEditorPageState();
}

class _ItemEditorPageState extends State<ItemEditorPage> {
  late final Map<VaultField, TextEditingController> _fields = {
    for (final (field, _, _) in _forms[widget.type]!)
      field: TextEditingController(),
  };
  late final String? _id = widget.entry?.id ?? widget.draft?.id;
  String _securityValue = '';
  VaultFields _saved = const {};

  /// What the vault holds as the draft, or null if there is none.
  VaultFields? _kept;
  bool _draftFailed = false;
  bool _ready = false;
  bool _busy = false;
  bool _done = false;
  String? _error;

  VaultController get _vault => widget.vault;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _start() async {
    try {
      if (_id != null) _saved = await _vault.api.edit(_id);
    } on VaultFailure catch (e) {
      if (!mounted) return;
      showError(context, e.message);
      Navigator.pop(context);
      return;
    }
    var values = widget.draft?.fields ?? _saved;
    final blocked = widget.draft != null && _vault.takePaste();
    if (widget.paste && _vault.takePaste()) {
      final text = await _clipboard();
      if (text != null) values = {VaultField.text: text};
    }
    if (!mounted) return;
    _kept = widget.draft?.fields;
    for (final MapEntry(:key, value: field) in _fields.entries) {
      field
        ..text = values[key] ?? ''
        ..addListener(_onChanged);
    }
    setState(() {
      _securityValue =
          values[VaultField.security] ?? (_id == null ? _security.first : '');
      _ready = true;
    });
    if (widget.draft != null) {
      showMessage(
        context,
        blocked
            ? 'Finish this unsaved item first, then paste again.'
            : 'Restored your unsaved changes',
        duration: const Duration(seconds: 4),
      );
    } else if (widget.paste) {
      _onChanged(); // Keeps the pasted text, encrypted, if the vault locks now.
    }
  }

  Future<String?> _clipboard() async {
    try {
      return (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } catch (_) {
      return null;
    }
  }

  VaultFields get _values => {
    for (final MapEntry(:key, value: field) in _fields.entries)
      if (field.text.isNotEmpty) key: field.text,
    if (widget.type == VaultType.wifi && _securityValue.isNotEmpty)
      VaultField.security: _securityValue,
  };

  bool get _dirty {
    final values = _values;
    if (_id == null) {
      values.remove(VaultField.security);
      return values.isNotEmpty;
    }
    return values.length != _saved.length ||
        values.entries.any((entry) => _saved[entry.key] != entry.value);
  }

  void _onChanged() {
    setState(() => _error = null);
    unawaited(_keepDraft());
  }

  /// Hands every change to the vault at once. Waiting for a pause in typing
  /// would lose the last words when the vault locks right after them.
  Future<void> _keepDraft() async {
    if (_done) return;
    final next = _dirty ? _values : null;
    if (mapEquals(next, _kept)) return; // Only the cursor moved.
    _kept = next;
    var failed = false;
    try {
      if (next == null) {
        await _vault.api.dropDraft();
      } else {
        await _vault.api.saveDraft(
          VaultDraft(id: _id, type: widget.type, fields: next),
        );
      }
    } on VaultFailure catch (e) {
      // The page still has everything, and the next change tries again.
      _kept = const {};
      failed = e.code != 'locked';
    }
    if (mounted && failed != _draftFailed) {
      setState(() => _draftFailed = failed);
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    if (_fields[VaultField.title]!.text.trim().isEmpty) {
      setState(() => _error = 'Add a title so you can find it again.');
      return;
    }
    setState(() => _busy = true);
    _done = true;
    final values = _values;
    values[VaultField.title] = values[VaultField.title]!.trim();
    final saved = await guardVault(
      context,
      () => _vault.save(_id, widget.type, values),
    );
    if (!mounted) return;
    if (saved) {
      final navigator = Navigator.of(context);
      showMessage(context, 'Saved in your vault');
      navigator.pop();
    } else {
      setState(() => _busy = _done = false);
      _kept = const {}; // Saving may have removed it before it failed.
      unawaited(_keepDraft());
    }
  }

  Future<void> _leave() async {
    if (_busy) return; // Being saved.
    if (!_ready) return Navigator.pop(context);
    if (!_dirty) return _discard();
    final discard = await confirm(
      context,
      title: 'Discard your changes?',
      message: 'What you typed here hasn’t been saved.',
      cancelLabel: 'Keep editing',
      confirmLabel: 'Discard',
      destructive: true,
    );
    if (discard && mounted) await _discard();
  }

  /// Closes only once the draft is gone, or it would come back later.
  Future<void> _discard() async {
    _done = true;
    final done = await guardVault(context, _vault.dropDraft);
    if (!mounted) return;
    if (done) {
      Navigator.pop(context);
    } else {
      _done = false;
    }
  }

  Future<void> _generate() async {
    final password = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => GeneratorSheet(_vault),
    );
    if (password != null) _fields[VaultField.password]?.text = password;
  }

  Future<void> _chooseSecurity() async {
    final value = await chooseOption(
      context,
      title: 'Security',
      selected: _securityValue,
      options: [
        for (final option in _security)
          SheetOption(
            option,
            option,
            option == 'None' ? Icons.lock_open_rounded : Icons.lock_outline,
          ),
      ],
    );
    if (value == null) return;
    setState(() => _securityValue = value);
    _onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final type = widget.type;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: VaultPage(
        title: _id == null ? 'New ${type.noun}' : 'Edit ${type.noun}',
        footer: Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _ready && !_busy ? _save : null,
                icon: const Icon(Icons.check_rounded, size: 20),
                label: BusyLabel('Save', busy: _busy),
              ),
            ),
          ],
        ),
        children: !_ready
            ? const []
            : [
                for (final (field, hint, max) in _forms[type]!)
                  VaultTextField(
                    label: switch (field) {
                      VaultField.username => 'Username or email',
                      _ => fieldLabel(field, type),
                    },
                    controller: _fields[field]!,
                    hint: hint,
                    maxLength: max,
                    secret: field == VaultField.password,
                    mono: field == VaultField.password,
                    lines: switch (field) {
                      VaultField.text => 12,
                      VaultField.note => 6,
                      _ => 1,
                    },
                    keyboard: switch (field) {
                      VaultField.username => TextInputType.emailAddress,
                      VaultField.website => TextInputType.url,
                      _ => null,
                    },
                    autofocus: field == VaultField.title && _id == null,
                    error: field == VaultField.title ? _error : null,
                    trailing: field == VaultField.password
                        ? IconButton(
                            tooltip: 'Generate password',
                            icon: const Icon(Icons.casino_outlined, size: 20),
                            onPressed: _generate,
                          )
                        : null,
                  ),
                if (type == VaultType.wifi)
                  GroupCard(
                    children: [
                      ListTile(
                        title: const Text('Security'),
                        subtitle: Text(
                          _securityValue.isEmpty ? 'Not set' : _securityValue,
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: _chooseSecurity,
                      ),
                    ],
                  ),
                if (_draftFailed)
                  const NoteBox(
                    'Your unsaved changes couldn’t be kept, so leaving now '
                    'would lose them. Free some storage, then save.',
                    icon: Icons.warning_amber_rounded,
                  )
                else
                  Text(
                    'If the vault locks before you save, your changes are kept '
                    'encrypted and come back when you unlock it.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
      ),
    );
  }
}

/// Makes passwords on the phone. Nothing is copied, kept or remembered: a
/// password only leaves this sheet with "Use password".
class GeneratorSheet extends StatefulWidget {
  const GeneratorSheet(this.vault, {super.key});
  final VaultController vault;

  @override
  State<GeneratorSheet> createState() => _GeneratorSheetState();
}

class _GeneratorSheetState extends State<GeneratorSheet> {
  int _length = 20;
  bool _upper = true;
  bool _lower = true;
  bool _digits = true;
  bool _symbols = true;
  bool _avoidAmbiguous = false;
  String _password = '';
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _generate();
  }

  Future<void> _generate() async {
    final request = ++_request;
    try {
      final password = await widget.vault.api.generate(
        length: _length,
        upper: _upper,
        lower: _lower,
        digits: _digits,
        symbols: _symbols,
        avoidAmbiguous: _avoidAmbiguous,
      );
      if (mounted && request == _request) setState(() => _password = password);
    } on VaultFailure {
      if (mounted) Navigator.pop(context);
    }
  }

  void _set(VoidCallback change) {
    setState(change);
    _generate();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final kinds = [_upper, _lower, _digits, _symbols].where((on) => on).length;
    Widget option(String label, bool value, ValueChanged<bool> set) {
      // One kind must stay on.
      final last = value && kinds == 1;
      return SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 24),
        dense: true,
        title: Text(label),
        value: value,
        onChanged: last ? null : (value) => _set(() => set(value)),
      );
    }

    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Text(
                'Generate password',
                style: theme.textTheme.titleMedium,
              ),
            ),
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 24),
              padding: const EdgeInsets.only(left: Space.m),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(Corner.control),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 72),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _password,
                          style: AppTheme.mono.copyWith(
                            fontSize: 16,
                            height: 1.5,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Make another',
                    icon: const Icon(Icons.refresh_rounded),
                    onPressed: _generate,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
              child: Text(
                'Length: $_length characters',
                style: theme.textTheme.labelMedium,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Slider(
                value: _length.toDouble(),
                min: 8,
                max: 64,
                divisions: 56,
                semanticFormatterCallback: (value) =>
                    '${value.round()} characters',
                onChanged: (value) {
                  if (value.round() != _length) {
                    _set(() => _length = value.round());
                  }
                },
              ),
            ),
            option('Capital letters', _upper, (value) => _upper = value),
            option('Small letters', _lower, (value) => _lower = value),
            option('Numbers', _digits, (value) => _digits = value),
            option('Symbols', _symbols, (value) => _symbols = value),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              dense: true,
              title: const Text('Leave out look-alikes'),
              subtitle: const Text('Such as l, 1, I, O and 0'),
              value: _avoidAmbiguous,
              onChanged: (value) => _set(() => _avoidAmbiguous = value),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
              child: FilledButton(
                onPressed: _password.isEmpty
                    ? null
                    : () => Navigator.pop(context, _password),
                child: const Text('Use password'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
