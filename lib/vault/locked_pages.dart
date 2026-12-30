import 'dart:async';

import 'package:cliply/theme/app_theme.dart';
import 'package:cliply/vault/vault_api.dart';
import 'package:cliply/vault/vault_controller.dart';
import 'package:cliply/vault/vault_widgets.dart';
import 'package:flutter/material.dart';

/// Says that there is a vault and how to open it, and nothing about what is in
/// it.
class LockedPage extends StatefulWidget {
  const LockedPage(this.vault, {super.key});
  final VaultController vault;

  @override
  State<LockedPage> createState() => _LockedPageState();
}

class _LockedPageState extends State<LockedPage> {
  final _password = TextEditingController();
  final _focus = FocusNode();
  late final AppLifecycleListener _lifecycle;
  VaultNotice? _notice;
  late final int _session;
  Timer? _timer;
  DateTime? _waitUntil;
  bool _busy = false;
  String? _error;

  VaultController get _vault => widget.vault;

  @override
  void initState() {
    super.initState();
    _session = _vault.session;
    _notice = _vault.takeNotice();
    _password.addListener(() => setState(() {}));
    _vault.addListener(_onStatus);
    _lifecycle = AppLifecycleListener(onResume: _maybePrompt);
    _startWait(_vault.status.wait);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybePrompt());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    _vault.removeListener(_onStatus);
    _password.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onStatus() {
    // Anything later belongs to the page that replaces this one.
    if (!mounted || _session != _vault.session) return;
    // The outcome of a copy or a backup arrives just after the vault locks.
    setState(() => _notice = _vault.takeNotice() ?? _notice);
    if (_waitUntil == null) _startWait(_vault.status.wait);
  }

  /// Shows Android's prompt by itself once for each visit, when Cliply is
  /// really in front.
  void _maybePrompt() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (!mounted || (state != null && state != AppLifecycleState.resumed)) {
      return;
    }
    if (_busy || !_vault.takePrompt()) return;
    _useBiometrics();
  }

  Future<void> _useBiometrics() async {
    if (_busy) return;
    setState(() => _busy = true);
    final message = await _vault.unlockWithBiometrics();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = message;
    });
  }

  Future<void> _unlock() async {
    if (_busy || _password.text.isEmpty || _waitUntil != null) return;
    setState(() => _busy = true);
    try {
      await _vault.unlock(_password.text);
    } on VaultFailure catch (e) {
      if (!mounted) return;
      _password.clear();
      setState(() => _error = e.code == 'wait' ? null : e.message);
      _startWait(e.wait);
      _focus.requestFocus();
    }
    if (mounted) setState(() => _busy = false);
  }

  void _startWait(Duration wait) {
    if (wait <= Duration.zero) return;
    _waitUntil = DateTime.now().add(wait);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (DateTime.now().isAfter(_waitUntil!)) {
        timer.cancel();
        _waitUntil = null;
      }
      setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = _vault.status;
    final wait = _waitUntil?.difference(DateTime.now());
    final seconds = wait == null ? 0 : wait.inSeconds + 1;
    final kind = status.biometricKind;
    // Beside the keyboard on a small screen, the password needs the room.
    final cramped =
        MediaQuery.viewInsetsOf(context).bottom > 0 &&
        MediaQuery.sizeOf(context).height -
                MediaQuery.viewInsetsOf(context).bottom <
            400;
    return VaultPage(
      title: 'Private Vault',
      onBack: _vault.close,
      padding: EdgeInsets.fromLTRB(24, cramped ? Space.s : 40, 24, 24),
      footer: cramped
          ? null
          : Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => pushVaultPage(context, ForgotPage(_vault)),
                    child: const Text('Forgot password?'),
                  ),
                ),
              ],
            ),
      children: [
        const PageHeading(Icons.lock_rounded, 'Vault is locked'),
        LeadText(
          wait != null
              ? 'Several wrong attempts. Your items are safe; wait a moment '
                    'before trying again.'
              : status.biometrics && status.passwordDue
              ? 'Enter your master password. Cliply asks for it every 14 days, '
                    'so you don’t forget it.'
              : status.canUseBiometrics
              ? 'Enter your master password, or use '
                    '${kind == 'fingerprint' ? 'your fingerprint' : kind}.'
              : 'Enter your master password.',
        ),
        if (_notice case final notice?) NoteBox.notice(notice),
        ValueListenableBuilder(
          valueListenable: _vault.clip,
          builder: (context, clip, _) => clip == null
              ? const SizedBox.shrink()
              : NoteBox(
                  'Paste it now. After ${clip.total.inSeconds} seconds Cliply '
                  'clears it if this app is open, or else when you come back, '
                  'and only if you haven’t copied something else.',
                  icon: Icons.timer_outlined,
                ),
        ),
        if (_vault.restoring == RestoreMode.merge)
          const NoteBox('Unlock to continue restoring your backup.')
        else if (_vault.pendingImport != null)
          const NoteBox('Unlock to move your clip into the vault.')
        else if (_vault.pasteIntoNew)
          const NoteBox('Unlock to save the copied text in your vault.'),
        if (status.biometricsReset)
          NoteBox(
            'The ${kind == 'fingerprint' ? 'fingerprints' : 'biometrics'} or '
            'screen lock on this phone changed, so Android cancelled quick '
            'unlock. Enter your password, then turn it on again in Vault '
            'settings.',
          ),
        VaultTextField(
          label: 'Master password',
          controller: _password,
          focusNode: _focus,
          secret: true,
          enabled: wait == null,
          // The keyboard would only cover the biometric prompt, or get in the way
          // of leaving to paste what was just copied.
          autofocus:
              !status.canUseBiometrics &&
              wait == null &&
              _vault.clip.value == null,
          action: TextInputAction.done,
          autofillHints: const [AutofillHints.password],
          error: _error,
          onSubmitted: _unlock,
        ),
        FilledButton(
          onPressed: _busy || wait != null || _password.text.isEmpty
              ? null
              : _unlock,
          child: wait != null
              ? Text(
                  'Try again in ${seconds ~/ 60}:'
                  '${(seconds % 60).toString().padLeft(2, '0')}',
                )
              : BusyLabel('Unlock', busy: _busy),
        ),
        if (status.canUseBiometrics) ...[
          const SizedBox(height: Space.s),
          OutlinedButton.icon(
            onPressed: _busy ? null : _useBiometrics,
            icon: const Icon(Icons.fingerprint_rounded, size: 20),
            label: Text('Use $kind'),
          ),
        ],
      ],
    );
  }
}

class ForgotPage extends StatelessWidget {
  const ForgotPage(this.vault, {super.key});
  final VaultController vault;

  @override
  Widget build(BuildContext context) => VaultPage(
    title: 'Forgot password',
    children: [
      const LeadText(
        'Cliply can’t see or reset your master password. Here is what you can '
        'still do.',
      ),
      if (vault.status.canUseBiometrics)
        NoteBox(
          'Your ${vault.status.biometricKind} still '
          '${vault.status.biometricKind == 'fingerprint' ? 'opens' : 'open'} '
          'the vault for now. Use it to look up what you need before starting '
          'again. It can’t set a new password.',
          icon: Icons.fingerprint_rounded,
        ),
      GroupCard(
        children: [
          ListTile(
            leading: const Icon(Icons.file_download_outlined),
            title: const Text('Start again from a backup'),
            subtitle: const Text(
              'Opens a vault backup with its own password. This vault is only '
              'replaced once the backup has been checked and you confirm.',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => vault.pickBackup(RestoreMode.replace),
          ),
        ],
      ),
      GroupCard(
        children: [
          ListTile(
            leading: const Icon(Icons.delete_outline_rounded),
            iconColor: Theme.of(context).colorScheme.error,
            textColor: Theme.of(context).colorScheme.error,
            title: const Text('Delete the vault'),
            subtitle: const Text('Start empty. The items can’t be recovered.'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => pushVaultPage(context, DeleteVaultPage(vault)),
          ),
        ],
      ),
    ],
  );
}

class DeleteVaultPage extends StatefulWidget {
  const DeleteVaultPage(this.vault, {super.key});
  final VaultController vault;

  @override
  State<DeleteVaultPage> createState() => _DeleteVaultPageState();
}

class _DeleteVaultPageState extends State<DeleteVaultPage> {
  final _typed = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _typed.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    setState(() => _busy = true);
    await guardVault(context, widget.vault.destroy);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final open = widget.vault.phase == VaultPhase.open;
    final backup = widget.vault.settings.lastBackup;
    return VaultPage(
      title: 'Delete vault',
      busy: _busy,
      footer: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: _busy ? null : () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
          ),
          const SizedBox(width: Space.s),
          Expanded(
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              onPressed: _typed.text.trim().toUpperCase() == 'DELETE' && !_busy
                  ? _delete
                  : null,
              child: BusyLabel('Delete vault', busy: _busy),
            ),
          ),
        ],
      ),
      children: [
        Text(
          'Delete all vault items?',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: Space.s),
        const LeadText(
          'Everything in the vault is removed from this phone and can’t be '
          'recovered without a vault backup. Your normal clips stay.',
        ),
        NoteBox(
          !open
              ? 'Anything that isn’t in a vault backup will be lost.'
              : backup == null
              ? 'No backup has been made on this phone.'
              : 'Last backup: ${dayAgo(backup)}. Anything added or changed '
                    'since then will be lost.',
          icon: Icons.warning_amber_rounded,
          warning: true,
        ),
        VaultTextField(
          label: 'Type DELETE to confirm',
          controller: _typed,
          action: TextInputAction.done,
        ),
      ],
    );
  }
}

String dayAgo(DateTime date) {
  final now = DateTime.now();
  final days = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(date.year, date.month, date.day)).inDays;
  return switch (days) {
    <= 0 => 'today',
    1 => 'yesterday',
    < 14 => '$days days ago',
    < 60 => '${days ~/ 7} weeks ago',
    _ => '${days ~/ 30} months ago',
  };
}

/// The vault file as a whole can't be opened. Nothing is removed unless the
/// person decides to.
class BrokenPage extends StatelessWidget {
  const BrokenPage(this.vault, {super.key});
  final VaultController vault;

  @override
  Widget build(BuildContext context) {
    final code = vault.problem?.code;
    return VaultPage(
      title: 'Private Vault',
      onBack: vault.close,
      padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
      children: [
        if (vault.takeNotice() case final notice?) NoteBox.notice(notice),
        PageHeading(
          Icons.warning_amber_rounded,
          code == 'newer' ? 'Update Cliply' : 'The vault can’t be opened',
        ),
        LeadText(switch (code) {
          'newer' =>
            'This vault was made by a newer version of Cliply. Update the app '
                'to open it. Nothing has been changed.',
          'damaged' =>
            'Its file is damaged. This isn’t about your password. The file has '
                'been kept as it is, and your normal clips aren’t affected.',
          _ =>
            'The phone’s storage may be full or busy. Nothing has been changed. '
                'Free some space, then try again.',
        }),
        if (code != 'newer') ...[
          FilledButton(onPressed: vault.retry, child: const Text('Try again')),
          const SizedBox(height: Space.s),
        ],
        if (code == 'damaged') ...[
          OutlinedButton(
            onPressed: () => vault.pickBackup(RestoreMode.replace),
            child: const Text('Restore from a vault backup'),
          ),
          const SizedBox(height: Space.s),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => pushVaultPage(context, DeleteVaultPage(vault)),
            child: const Text('Delete the vault'),
          ),
        ],
      ],
    );
  }
}
