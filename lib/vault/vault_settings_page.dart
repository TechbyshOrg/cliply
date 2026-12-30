import 'package:cliply/theme/app_theme.dart';
import 'package:cliply/vault/backup_pages.dart';
import 'package:cliply/vault/locked_pages.dart';
import 'package:cliply/vault/vault_api.dart';
import 'package:cliply/vault/vault_controller.dart';
import 'package:cliply/vault/vault_widgets.dart';
import 'package:cliply/widgets/feedback.dart';
import 'package:flutter/material.dart';

String _span(int seconds) => switch (seconds) {
  0 => 'Never',
  60 => 'After 1 minute',
  < 60 => 'After $seconds seconds',
  _ => 'After ${seconds ~/ 60} minutes',
};

class VaultSettingsPage extends StatelessWidget {
  const VaultSettingsPage(this.vault, {super.key});
  final VaultController vault;

  /// A change that keeps secrets exposed for longer needs the master password;
  /// the vault itself insists on it.
  Future<void> _change(BuildContext context, VaultSettings next) async {
    final old = vault.settings;
    int span(int seconds) => seconds == 0 ? 1 << 30 : seconds;
    final weaker =
        next.autoLock > old.autoLock ||
        span(next.clear) > span(old.clear) ||
        (old.lockAfterCopy && !next.lockAfterCopy) ||
        (next.tapToReveal && !old.tapToReveal);
    if (!weaker) {
      await guardVault(context, () => vault.changeSettings(next));
      return;
    }
    await confirmWithPassword(
      context,
      title: 'Confirm it’s you',
      message: 'This makes your items or copied text easier to see or use.',
      confirmLabel: 'Change',
      action: (password) => vault.changeSettings(next, password: password),
    );
  }

  Future<void> _chooseAutoLock(BuildContext context) async {
    final seconds = await _choose(
      context,
      title: 'Lock when inactive',
      selected: vault.settings.autoLock,
      options: const [30, 60, 120, 300],
      note:
          'The vault also locks at once whenever you leave Cliply or the '
          'screen turns off.',
    );
    if (seconds != null && context.mounted) {
      await _change(context, vault.settings.copyWith(autoLock: seconds));
    }
  }

  Future<void> _chooseClear(BuildContext context) async {
    final seconds = await _choose(
      context,
      title: 'Clear copied secrets',
      selected: vault.settings.clear,
      options: const [15, 30, 60, 0],
      note:
          'When the time is up, Cliply checks whether the clipboard still '
          'holds its copy, and clears it if so. Android allows that check only '
          'while Cliply is open, so clearing can be late, and it isn’t '
          'guaranteed. With Never, Cliply doesn’t try.\n\n'
          'Android 13 and later usually clears the clipboard after about an '
          'hour. Your keyboard or another app may keep its own history, which '
          'Cliply can’t clear.',
    );
    if (seconds != null && context.mounted) {
      await _change(context, vault.settings.copyWith(clear: seconds));
    }
  }

  Future<void> _setBiometrics(BuildContext context, bool on) async {
    if (!on) {
      await guardVault(context, vault.disableBiometrics);
      return;
    }
    final kind = vault.status.biometricKind;
    final done = await confirmWithPassword(
      context,
      title:
          'Turn on ${kind == 'fingerprint' ? 'fingerprint' : 'biometric'} '
          'unlock',
      message:
          'Anyone whose ${kind == 'fingerprint' ? 'fingerprint' : 'biometrics'} '
          '${kind == 'fingerprint' ? 'is' : 'are'} saved on this phone will be '
          'able to open the vault.',
      confirmLabel: 'Continue',
      action: vault.enableBiometrics,
    );
    if (done && context.mounted) showMessage(context, 'Turned on');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: vault,
    builder: (context, _) {
      final (settings, status) = (vault.settings, vault.status);
      final kind = status.biometricKind;
      final error = Theme.of(context).colorScheme.error;
      Widget toggle(
        IconData icon,
        String title,
        String? subtitle,
        bool value,
        VaultSettings Function(bool on) next,
      ) => SwitchListTile(
        secondary: Icon(icon),
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle),
        value: value,
        onChanged: (on) => _change(context, next(on)),
      );
      return VaultPage(
        title: 'Vault settings',
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const _Heading('Unlocking'),
          if (kind != null)
            SwitchListTile(
              secondary: const Icon(Icons.fingerprint_rounded),
              title: Text('Unlock with $kind'),
              subtitle: const Text('Your master password always works too'),
              value: status.biometrics,
              onChanged: (on) => _setBiometrics(context, on),
            ),
          ListTile(
            leading: const Icon(Icons.key_outlined),
            title: const Text('Change master password'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => pushVaultPage(context, ChangePasswordPage(vault)),
          ),
          ListTile(
            leading: const Icon(Icons.schedule_rounded),
            title: const Text('Lock when inactive'),
            subtitle: Text(_span(settings.autoLock)),
            onTap: () => _chooseAutoLock(context),
          ),
          const _Heading('Copying'),
          ListTile(
            leading: const Icon(Icons.timer_outlined),
            title: const Text('Clear copied secrets'),
            subtitle: Text(
              settings.clear == 0
                  ? 'Never'
                  : 'After ${_span(settings.clear)}, or when you come back to '
                        'Cliply',
            ),
            onTap: () => _chooseClear(context),
          ),
          toggle(
            Icons.lock_outline_rounded,
            'Lock after copying',
            null,
            settings.lockAfterCopy,
            (on) => settings.copyWith(lockAfterCopy: on),
          ),
          const _Heading('Showing'),
          toggle(
            Icons.badge_outlined,
            'Hide usernames in the list',
            'Also hides network names',
            settings.hideDetails,
            (on) => settings.copyWith(hideDetails: on),
          ),
          toggle(
            Icons.touch_app_outlined,
            'Tap to show',
            'Tap the eye instead of holding it. Shows a value for 10 seconds',
            settings.tapToReveal,
            (on) => settings.copyWith(tapToReveal: on),
          ),
          const _Heading('Backup and removal'),
          ListTile(
            leading: const Icon(Icons.file_upload_outlined),
            title: const Text('Encrypted backup'),
            subtitle: Text(
              settings.lastBackup == null
                  ? 'No backup made on this phone yet'
                  : 'Last backup: ${dayAgo(settings.lastBackup!)}',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => pushVaultPage(context, BackupPage(vault)),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline_rounded),
            iconColor: error,
            textColor: error,
            title: const Text('Delete vault'),
            subtitle: const Text('Removes every item from this phone for good'),
            onTap: () => pushVaultPage(context, DeleteVaultPage(vault)),
          ),
        ],
      );
    },
  );
}

Future<int?> _choose(
  BuildContext context, {
  required String title,
  required int selected,
  required List<int> options,
  required String note,
}) => showModalBottomSheet<int>(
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
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
          for (final option in options)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              selected: option == selected,
              title: Text(_span(option)),
              trailing: option == selected
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () => Navigator.pop(context, option),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
            child: Text(note, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    ),
  ),
);

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.l, 20, Space.l, Space.xs),
        child: Text(
          text,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }
}

class ChangePasswordPage extends StatefulWidget {
  const ChangePasswordPage(this.vault, {super.key});
  final VaultController vault;

  @override
  State<ChangePasswordPage> createState() => _ChangePasswordPageState();
}

class _ChangePasswordPageState extends State<ChangePasswordPage> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  bool _ready = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _current.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    super.dispose();
  }

  Future<void> _change() async {
    final hadBiometrics = widget.vault.status.biometrics;
    setState(() => (_busy = true, _error = null));
    try {
      await widget.vault.changePassword(_current.text, _next.text);
      if (!mounted) return;
      final navigator = Navigator.of(context);
      showMessage(
        context,
        hadBiometrics
            ? 'Master password changed. Turn on '
                  '${widget.vault.status.biometricKind ?? 'biometric'} unlock '
                  'again if you want it.'
            : 'Master password changed',
        duration: const Duration(seconds: 5),
      );
      navigator.pop();
    } on VaultFailure catch (e) {
      if (!mounted) return;
      _current.clear();
      setState(() {
        _busy = false;
        _error = switch (e.code) {
          'damaged' =>
            'Some items can’t be read. Restore or remove them first. Your '
                'password hasn’t changed.',
          _ => e.message,
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) => VaultPage(
    title: 'Change master password',
    busy: _busy,
    footer: Row(
      children: [
        Expanded(
          child: FilledButton(
            onPressed: _ready && _current.text.isNotEmpty && !_busy
                ? _change
                : null,
            child: BusyLabel('Change password', busy: _busy),
          ),
        ),
      ],
    ),
    children: [
      const LeadText(
        'Everything in the vault is encrypted again with a new key. Backups '
        'you’ve already made keep their own passwords.',
      ),
      VaultTextField(
        label: 'Current master password',
        controller: _current,
        secret: true,
        autofocus: true,
        autofillHints: const [AutofillHints.password],
        error: _error,
      ),
      NewPasswordFields(
        vault: widget.vault,
        label: 'New master password',
        controller: _next,
        onChanged: (ready) => setState(() => _ready = ready),
      ),
      const NoteBox(
        'Cliply can’t recover this password. Without it and without a vault '
        'backup, your items are gone for good.',
      ),
    ],
  );
}
