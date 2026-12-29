import 'package:cliply/vault/vault_api.dart';
import 'package:cliply/vault/vault_controller.dart';
import 'package:cliply/vault/vault_widgets.dart';
import 'package:cliply/theme/app_theme.dart';
import 'package:cliply/widgets/feedback.dart';
import 'package:flutter/material.dart';

/// Moves one normal clip in. The order matters: the vault's copy is written and
/// read back first, and only then is the clip removed. If anything stops in
/// between, the clip is still there and moving it again adds no second copy.
class MoveClipPage extends StatefulWidget {
  const MoveClipPage(this.vault, {super.key});
  final VaultController vault;

  @override
  State<MoveClipPage> createState() => _MoveClipPageState();
}

class _MoveClipPageState extends State<MoveClipPage> {
  late final VaultImport _clip = widget.vault.pendingImport!;
  late final _title = TextEditingController(text: _clip.title);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _move() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Add a title so you can find it again.');
      return;
    }
    setState(() => _busy = true);
    final vault = widget.vault;
    try {
      await vault.api.import(title, _clip.text);
    } on VaultFailure catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showError(
        context,
        e.code == 'too_large'
            ? 'This clip is too long for the vault. It hasn’t been changed.'
            : '${e.message} Your clip hasn’t been changed.',
      );
      return;
    }
    // Stored and checked. From here on, nothing can be lost.
    vault.pendingImport = null;
    var removed = false;
    try {
      removed = await _clip.removeSource();
    } catch (_) {
      // Told below.
    }
    vault.notice = removed
        ? const VaultNotice('Moved to your vault', done: true)
        : const VaultNotice(
            'Saved in your vault, but the normal clip is still there. Delete it '
            'yourself.',
          );
    await vault.retry();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Going back means the same as Cancel.
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && !_busy) widget.vault.close();
    },
    child: _page(context),
  );

  Widget _page(BuildContext context) => VaultPage(
    title: 'Move to vault',
    footer: Row(
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: _busy ? null : widget.vault.close,
            child: const Text('Cancel'),
          ),
        ),
        const SizedBox(width: Space.s),
        Expanded(
          child: FilledButton(
            onPressed: _busy ? null : _move,
            child: BusyLabel('Move', busy: _busy),
          ),
        ),
      ],
    ),
    children: [
      const LeadText(
        'Cliply saves this clip as private text in your vault, checks it, and '
        'then deletes the normal clip.',
      ),
      VaultTextField(
        label: 'Title',
        controller: _title,
        maxLength: 200,
        error: _error,
        action: TextInputAction.done,
      ),
      const NoteBox(
        'Other copies aren’t removed: earlier exports, Android backups, repair '
        'copies Cliply made of a damaged clip list, messages, and your '
        'keyboard’s history. If this is a password, change it as well.',
      ),
      Text(
        'This can’t be undone from the clip list.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );
}
