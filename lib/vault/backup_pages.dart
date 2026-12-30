import 'package:cliply/theme/app_theme.dart';
import 'package:cliply/vault/locked_pages.dart';
import 'package:cliply/vault/vault_api.dart';
import 'package:cliply/vault/vault_controller.dart';
import 'package:cliply/vault/vault_widgets.dart';
import 'package:cliply/widgets/feedback.dart';
import 'package:flutter/material.dart';

class BackupPage extends StatelessWidget {
  const BackupPage(this.vault, {super.key});
  final VaultController vault;

  @override
  Widget build(BuildContext context) {
    final last = vault.settings.lastBackup;
    return VaultPage(
      title: 'Encrypted backup',
      children: [
        const LeadText(
          'A backup file is the only way to get your items back if this phone '
          'is lost or reset, or if you forget your master password.',
        ),
        GroupCard(
          children: [
            ListTile(
              leading: const Icon(Icons.file_upload_outlined),
              title: const Text('Create backup'),
              subtitle: Text(
                [
                  countItems(vault.entries.length),
                  if (last != null) 'Last backup: ${dayAgo(last)}',
                ].join(' · '),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => pushVaultPage(context, CreateBackupPage(vault)),
            ),
          ],
        ),
        GroupCard(
          children: [
            ListTile(
              leading: const Icon(Icons.file_download_outlined),
              title: const Text('Add items from a backup'),
              subtitle: const Text(
                'Adds what’s missing. Nothing here is replaced or removed.',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => vault.pickBackup(RestoreMode.merge),
            ),
          ],
        ),
        const SizedBox(height: Space.xs),
        Text(
          'A backup holds your saved items. Unfinished forms and vault settings '
          'are left out.\n\n'
          'Keep the file somewhere other than this phone, and keep its password '
          'somewhere else again. Without the password, no one can open the '
          'file, including us.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

String _date(DateTime date) {
  const months = [
    'January', 'February', 'March', 'April', 'May', 'June', 'July', //
    'August', 'September', 'October', 'November', 'December',
  ];
  return '${date.day} ${months[date.month - 1]} ${date.year}';
}

class CreateBackupPage extends StatefulWidget {
  const CreateBackupPage(this.vault, {super.key});
  final VaultController vault;

  @override
  State<CreateBackupPage> createState() => _CreateBackupPageState();
}

class _CreateBackupPageState extends State<CreateBackupPage> {
  final _master = TextEditingController();
  final _password = TextEditingController();
  bool _ready = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _master.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _master.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    setState(() => (_busy = true, _error = null));
    try {
      await widget.vault.backup(_master.text, _password.text);
    } on VaultFailure catch (e) {
      if (!mounted) return;
      _master.clear();
      setState(
        () => _error = e.code == 'damaged'
            ? 'Some items can’t be read. Restore or remove them first, so the '
                  'backup is complete.'
            : e.message,
      );
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => VaultPage(
    title: 'Create backup',
    busy: _busy,
    footer: Row(
      children: [
        Expanded(
          child: FilledButton(
            onPressed: _ready && _master.text.isNotEmpty && !_busy
                ? _create
                : null,
            child: BusyLabel('Choose location', busy: _busy),
          ),
        ),
      ],
    ),
    children: [
      const LeadText(
        'Choose a password for this file. It stays the same if you change your '
        'master password later.',
      ),
      VaultTextField(
        label: 'Your master password',
        controller: _master,
        secret: true,
        autofocus: true,
        autofillHints: const [AutofillHints.password],
        error: _error,
      ),
      NewPasswordFields(
        vault: widget.vault,
        label: 'New backup password',
        controller: _password,
        onChanged: (ready) => setState(() => _ready = ready),
      ),
      const NoteBox('The vault locks while you choose where to save the file.'),
    ],
  );
}

/// Opens the chosen backup and says what it holds. Nothing changes until the
/// whole file has been checked and the person agrees.
class RestorePage extends StatefulWidget {
  const RestorePage(this.vault, {super.key});
  final VaultController vault;

  @override
  State<RestorePage> createState() => _RestorePageState();
}

class _RestorePageState extends State<RestorePage> {
  final _password = TextEditingController();
  late final RestoreMode _mode = widget.vault.restoring!;
  late final String _file = widget.vault.restoreFile ?? 'Vault backup';
  bool _busy = false;
  String? _error;
  RestorePlan? _plan;

  VaultController get _vault => widget.vault;

  @override
  void initState() {
    super.initState();
    _password.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    if (_busy || _password.text.isEmpty) return;
    setState(() => (_busy = true, _error = null));
    try {
      final plan = await _vault.api.openBackup(_password.text);
      if (!mounted) return;
      if (_mode == RestoreMode.replace) {
        setState(() => _plan = plan);
      } else {
        setState(() => _busy = false);
        await _merge(plan);
      }
    } on VaultFailure catch (e) {
      if (!mounted) return;
      _password.clear();
      setState(() => _error = '${e.message} Your vault hasn’t changed.');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _merge(RestorePlan plan) async {
    final details = [
      'This backup from ${_date(plan.created)} has '
          '${countItems(plan.total)}.',
      if (plan.identical > 0)
        '${plan.identical} ${plan.identical == 1 ? 'is' : 'are'} already in '
            'your vault and will be skipped.',
      if (plan.conflicts > 0)
        '${plan.conflicts} ${plan.conflicts == 1 ? 'differs' : 'differ'} from '
            'the item here, so both versions will be kept.',
    ].join(' ');
    final navigator = Navigator.of(context);
    if (plan.added == 0) {
      await showDialog<void>(
        context: context,
        useRootNavigator: false,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Nothing new to restore'),
          content: Text(details),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      await _vault.cancelRestore();
      if (mounted) navigator.pop();
      return;
    }
    final proceed = await confirm(
      context,
      title: 'Add ${countItems(plan.added)}?',
      message: '$details Nothing here is replaced or removed.',
      confirmLabel: 'Add',
    );
    if (!proceed || !mounted) return;
    final done = await guardVault(context, _vault.mergeBackup);
    if (!done || !mounted) return;
    showMessage(context, 'Added ${countItems(plan.added)}');
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    if (plan != null) return _ReplacePage(_vault, plan);
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _vault.cancelRestore();
      },
      child: VaultPage(
        title: 'Restore backup',
        busy: _busy,
        footer: Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: _busy || _password.text.isEmpty ? null : _open,
                child: BusyLabel('Open backup', busy: _busy),
              ),
            ),
          ],
        ),
        children: [
          LeadText(_file),
          VaultTextField(
            label: 'Backup password',
            controller: _password,
            secret: true,
            autofocus: true,
            action: TextInputAction.done,
            autofillHints: const [AutofillHints.password],
            error: _error,
            onSubmitted: _open,
          ),
          Text(
            'This is the password chosen for the backup file, which may differ '
            'from your master password. The file is checked first; nothing '
            'changes until you confirm.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// The backup has been opened and checked. Asks for the new master password
/// and, if a vault exists, for a deliberate confirmation.
class _ReplacePage extends StatefulWidget {
  const _ReplacePage(this.vault, this.plan);
  final VaultController vault;
  final RestorePlan plan;

  @override
  State<_ReplacePage> createState() => _ReplacePageState();
}

class _ReplacePageState extends State<_ReplacePage> {
  final _password = TextEditingController();
  final _typed = TextEditingController();
  bool _ready = false;
  bool _busy = false;

  late final bool _replaces =
      widget.vault.status.exists || widget.vault.phase == VaultPhase.broken;

  @override
  void initState() {
    super.initState();
    _typed.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _password.dispose();
    _typed.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    setState(() => _busy = true);
    await guardVault(
      context,
      () => widget.vault.replaceWithBackup(_password.text),
    );
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final confirmed =
        !_replaces || _typed.text.trim().toUpperCase() == 'REPLACE';
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) widget.vault.cancelRestore();
      },
      child: VaultPage(
        title: 'Restore backup',
        busy: _busy,
        footer: Row(
          children: [
            Expanded(
              child: FilledButton(
                style: _replaces
                    ? FilledButton.styleFrom(
                        backgroundColor: scheme.error,
                        foregroundColor: scheme.onError,
                      )
                    : null,
                onPressed: _ready && confirmed && !_busy ? _restore : null,
                child: BusyLabel(
                  _replaces ? 'Replace vault' : 'Restore vault',
                  busy: _busy,
                ),
              ),
            ),
          ],
        ),
        children: [
          NoteBox(
            'The backup from ${_date(widget.plan.created)} '
            'is complete and has ${countItems(widget.plan.total)}.',
            icon: Icons.check_circle_outline_rounded,
          ),
          const LeadText(
            'Now choose the master password for this phone. It can be a new '
            'one. Cliply can’t recover it.',
          ),
          NewPasswordFields(
            vault: widget.vault,
            label: 'New master password',
            controller: _password,
            onChanged: (ready) => setState(() => _ready = ready),
          ),
          if (_replaces) ...[
            const NoteBox(
              'The vault on this phone will be deleted, with its unfinished '
              'forms and settings, and replaced by this backup. Items that '
              'aren’t in the backup will be lost. Your normal clips stay.',
              icon: Icons.warning_amber_rounded,
              warning: true,
            ),
            VaultTextField(
              label: 'Type REPLACE to confirm',
              controller: _typed,
              action: TextInputAction.done,
            ),
          ],
        ],
      ),
    );
  }
}
