import 'package:cliply/theme/app_theme.dart';
import 'package:cliply/vault/vault_api.dart';
import 'package:cliply/vault/vault_controller.dart';
import 'package:cliply/vault/vault_widgets.dart';
import 'package:cliply/widgets/feedback.dart';
import 'package:flutter/material.dart';

class IntroPage extends StatelessWidget {
  const IntroPage(this.vault, {super.key});
  final VaultController vault;

  @override
  Widget build(BuildContext context) => VaultPage(
    onBack: vault.close,
    padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
    footer: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton(
          onPressed: () => pushVaultPage(context, NewVaultPage(vault)),
          child: const Text('Set up vault'),
        ),
        const SizedBox(height: Space.xs),
        TextButton(
          onPressed: () => vault.pickBackup(RestoreMode.replace),
          child: const Text('Restore from a vault backup'),
        ),
      ],
    ),
    children: [
      if (vault.takeNotice() case final notice?) NoteBox.notice(notice),
      const PageHeading(Icons.lock_rounded, 'Private Vault'),
      if (vault.pendingImport != null)
        const LeadText(
          'Set up your vault first. Your clip is moved after that.',
        )
      else
        const LeadText(
          'An encrypted place in Cliply for logins, Wi-Fi details and private '
          'text.',
        ),
      const PointTile(
        Icons.key_outlined,
        'Encrypted with your password',
        'Items are stored encrypted. You unlock them with a master password '
            'only you know.',
      ),
      const PointTile(
        Icons.notes_rounded,
        'Separate from your clips',
        'Vault items never appear in search, favorites, exports or Android '
            'backup.',
      ),
      const PointTile(
        Icons.info_outline_rounded,
        'No one can reset it for you',
        'Fingerprint or face unlock can’t either. If you forget the password '
            'or lose this phone, only a vault backup can bring your items back.',
      ),
    ],
  );
}

class NewVaultPage extends StatefulWidget {
  const NewVaultPage(this.vault, {super.key});
  final VaultController vault;

  @override
  State<NewVaultPage> createState() => _NewVaultPageState();
}

class _NewVaultPageState extends State<NewVaultPage> {
  final _password = TextEditingController();
  bool _ready = false;
  bool _understood = false;
  bool _busy = false;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    setState(() => _busy = true);
    await guardVault(context, () => widget.vault.create(_password.text));
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => VaultPage(
    title: 'Master password',
    busy: _busy,
    footer: Row(
      children: [
        Expanded(
          child: FilledButton(
            onPressed: _ready && _understood && !_busy ? _create : null,
            child: BusyLabel('Create vault', busy: _busy),
          ),
        ),
      ],
    ),
    children: [
      const LeadText(
        'Use at least 15 characters. Four or five unrelated words are strong '
        'and easier to remember. Spaces and any language are fine.',
      ),
      NewPasswordFields(
        vault: widget.vault,
        label: 'Password',
        controller: _password,
        autofocus: true,
        onChanged: (ready) => setState(() => _ready = ready),
      ),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: _understood,
        onChanged: (value) => setState(() => _understood = value ?? false),
        title: const Text(
          'I understand that Cliply can’t recover this password.',
        ),
      ),
      const SizedBox(height: Space.s),
      Text(
        'For your safety, this page is cleared if you leave Cliply before '
        'creating the vault.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );
}

/// Offered once, straight after setup, and only if the phone's strong
/// biometrics can release a key.
class BiometricOfferPage extends StatefulWidget {
  const BiometricOfferPage(this.vault, {super.key});
  final VaultController vault;

  @override
  State<BiometricOfferPage> createState() => _BiometricOfferPageState();
}

class _BiometricOfferPageState extends State<BiometricOfferPage> {
  // The password typed a moment ago is the proof that turning this on needs.
  String? _password;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _password = widget.vault.setupPassword;
    widget.vault.setupPassword = null;
  }

  @override
  void dispose() {
    _password = null;
    super.dispose();
  }

  Future<void> _turnOn() async {
    final password = _password;
    if (password == null || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.vault.enableBiometrics(password);
      if (!mounted) return;
      final navigator = Navigator.of(context);
      showMessage(context, 'Turned on');
      navigator.pop();
    } on VaultFailure catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      if (e.reason == 'cancelled' || e.code == 'locked') return;
      showError(
        context,
        e.reason == 'unsupported'
            ? 'This phone can’t protect a key well enough for this. Use your '
                  'master password.'
            : 'That didn’t work. You can try again here or in Vault settings.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final kind = widget.vault.status.biometricKind ?? 'biometrics';
    final finger = kind == 'fingerprint';
    return VaultPage(
      busy: _busy,
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton(
            onPressed: _busy ? null : _turnOn,
            child: BusyLabel('Turn on', busy: _busy),
          ),
          const SizedBox(height: Space.s),
          OutlinedButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Use password only'),
          ),
        ],
      ),
      children: [
        PageHeading(
          Icons.fingerprint_rounded,
          finger ? 'Unlock with your fingerprint?' : 'Unlock with biometrics?',
        ),
        const LeadText(
          'It’s quicker than typing your master password each time.',
        ),
        const PointTile(
          Icons.key_outlined,
          'Keep your password',
          'Cliply asks for it every 14 days, so you don’t forget it, and for '
              'important changes.',
        ),
        PointTile(
          Icons.fingerprint_rounded,
          'Everyone enrolled on this phone',
          finger
              ? 'Any fingerprint saved in Android settings can open the vault. '
                    'Adding a new one turns this off.'
              : 'Any fingerprint or face that Android accepts as strong can '
                    'open the vault. Adding a new one turns this off.',
        ),
      ],
    );
  }
}
