import 'dart:async';

import 'package:cliply/theme/app_theme.dart';
import 'package:cliply/vault/vault_api.dart';
import 'package:cliply/vault/vault_controller.dart';
import 'package:cliply/widgets/bottom_bar.dart';
import 'package:cliply/widgets/feedback.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void pushVaultPage(BuildContext context, Widget page) {
  // Otherwise the keyboard returns with the page below.
  FocusManager.instance.primaryFocus?.unfocus();
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
}

/// Runs [action] and shows what went wrong, if anything. True if it worked.
Future<bool> guardVault(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
    return true;
  } on VaultFailure catch (e) {
    // After locking, the locked page already says everything.
    if (context.mounted && e.code != 'locked') showError(context, e.message);
    return false;
  }
}

/// A page of the vault: scrolls as a whole, with actions fixed at the bottom.
class VaultPage extends StatelessWidget {
  const VaultPage({
    super.key,
    this.title = '',
    this.actions,
    this.onBack,
    this.busy = false,
    required this.children,
    this.footer,
    this.padding = const EdgeInsets.fromLTRB(Space.l, Space.xs, Space.l, 24),
  });

  final String title;
  final List<Widget>? actions;

  /// For the first page, which has nothing below it to go back to.
  final VoidCallback? onBack;

  /// Keeps the page open until the work it started has an outcome to show.
  final bool busy;
  final List<Widget> children;
  final Widget? footer;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    // Beside the keyboard on a small screen, what is typed needs the room. The
    // actions then follow the fields instead of covering them.
    final cramped =
        keyboard > 0 && MediaQuery.sizeOf(context).height - keyboard < 400;
    final footer = cramped ? null : this.footer;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          leading: onBack == null ? null : BackButton(onPressed: onBack),
          title: Text(title),
          actions: actions,
        ),
        body: SafeArea(
          bottom: footer == null,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: Space.readable),
              child: AutofillGroup(
                // Password managers may fill a password in, but aren't asked to
                // save one.
                onDisposeAction: AutofillContextAction.cancel,
                child: ListView(
                  padding: cramped ? padding.copyWith(top: Space.xs) : padding,
                  children: [
                    ...children,
                    if (cramped && this.footer != null)
                      Padding(
                        padding: const EdgeInsets.only(top: Space.l),
                        child: this.footer,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        bottomNavigationBar: footer == null
            ? null
            : BottomBar(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Space.l,
                    vertical: Space.s,
                  ),
                  child: footer,
                ),
              ),
      ),
    );
  }
}

class LeadText extends StatelessWidget {
  const LeadText(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: Space.l),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

/// Icon and heading at the top of a page that isn't a list.
class PageHeading extends StatelessWidget {
  const PageHeading(this.icon, this.title, {super.key});
  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 34, color: theme.colorScheme.primary),
        const SizedBox(height: 14),
        Semantics(
          header: true,
          child: Text(title, style: theme.textTheme.titleLarge),
        ),
        const SizedBox(height: 6),
      ],
    );
  }
}

/// An icon with a heading and an explanation.
class PointTile extends StatelessWidget {
  const PointTile(this.icon, this.title, this.text, {super.key});
  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 22, color: theme.colorScheme.primary),
          const SizedBox(width: Space.l),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleSmall),
                const SizedBox(height: 2),
                Text(
                  text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A quiet box for something worth knowing on this page.
class NoteBox extends StatelessWidget {
  const NoteBox(
    this.text, {
    super.key,
    this.icon = Icons.info_outline_rounded,
    this.warning = false,
    this.action,
  });
  NoteBox.notice(VaultNotice notice, {super.key})
    : text = notice.text,
      icon = notice.done
          ? Icons.check_circle_outline_rounded
          : Icons.info_outline_rounded,
      warning = false,
      action = null;

  final String text;
  final IconData icon;
  final bool warning;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = warning ? scheme.onErrorContainer : scheme.onPrimaryContainer;
    return Semantics(
      container: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: Space.l),
        padding: const EdgeInsets.all(Space.m),
        decoration: BoxDecoration(
          // Not the grey of the text fields, which it would be mistaken for.
          color: warning ? scheme.errorContainer : scheme.primaryContainer,
          borderRadius: BorderRadius.circular(Corner.control),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 20, color: ink),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    text,
                    style: theme.textTheme.bodyMedium?.copyWith(color: ink),
                  ),
                ),
              ],
            ),
            ?action,
          ],
        ),
      ),
    );
  }
}

/// Rows grouped in one card, as on the item and backup pages.
class GroupCard extends StatelessWidget {
  const GroupCard({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.m),
      child: Material(
        color: scheme.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corner.card),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        child: Column(
          children: [
            for (final (i, child) in children.indexed) ...[
              if (i > 0) const Divider(),
              child,
            ],
          ],
        ),
      ),
    );
  }
}

/// A text field that keeps what is typed to itself: no suggestions, no request
/// to learn from it, and no Copy, Cut, Share or Translate in its menu.
class VaultTextField extends StatefulWidget {
  const VaultTextField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.error,
    this.secret = false,
    this.toggleLabel,
    this.mono = false,
    this.lines = 1,
    this.maxLength,
    this.autofocus = false,
    this.enabled = true,
    this.keyboard,
    this.autofillHints,
    this.action = TextInputAction.next,
    this.onSubmitted,
    this.focusNode,
    this.trailing,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final String? error;

  /// Starts hidden, with a button to show it.
  final bool secret;

  /// What that button shows, where [label] doesn't name it.
  final String? toggleLabel;
  final bool mono;
  final int lines;
  final int? maxLength;
  final bool autofocus;
  final bool enabled;
  final TextInputType? keyboard;

  /// Only given for master and backup passwords, so that a password manager can
  /// fill them. Null keeps Autofill away from vault items.
  final List<String>? autofillHints;
  final TextInputAction action;
  final VoidCallback? onSubmitted;
  final FocusNode? focusNode;
  final Widget? trailing;

  @override
  State<VaultTextField> createState() => _VaultTextFieldState();
}

class _VaultTextFieldState extends State<VaultTextField> {
  bool _shown = false;
  late final AppLifecycleListener _lifecycle;

  /// Android reports touches as use of the vault, but not typing.
  void _touch() => unawaited(VaultApi().touch().catchError((_) {}));

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_touch);
    _lifecycle = AppLifecycleListener(
      onInactive: () {
        if (_shown) setState(() => _shown = false);
      },
    );
  }

  @override
  void dispose() {
    widget.controller.removeListener(_touch);
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hidden = widget.secret && !_shown;
    final label = widget.toggleLabel ?? widget.label.toLowerCase();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(widget.label, style: theme.textTheme.labelMedium),
            ),
          ),
          Semantics(
            label: widget.label,
            child: Actions(
              actions: noCopying,
              child: TextField(
                controller: widget.controller,
                focusNode: widget.focusNode,
                autofocus: widget.autofocus,
                // Brings the label above into view as well.
                scrollPadding: EdgeInsets.fromLTRB(
                  20,
                  12 + MediaQuery.textScalerOf(context).scale(20),
                  20,
                  20,
                ),
                enabled: widget.enabled,
                obscureText: hidden,
                maxLines: widget.lines,
                minLines: widget.lines == 1 ? null : 4,
                inputFormatters: [
                  if (widget.maxLength case final max?)
                    LengthLimitingTextInputFormatter(max),
                ],
                // While it is hidden, Flutter tells the keyboard that this is a
                // password, but only if "visiblePassword" isn't set as well.
                // Keyboards then stop showing each key they are given.
                keyboardType:
                    widget.keyboard ??
                    (widget.lines > 1
                        ? TextInputType.multiline
                        : widget.secret && !hidden
                        ? TextInputType.visiblePassword
                        : TextInputType.text),
                textInputAction: widget.lines == 1 ? widget.action : null,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                smartDashesType: SmartDashesType.disabled,
                smartQuotesType: SmartQuotesType.disabled,
                spellCheckConfiguration:
                    const SpellCheckConfiguration.disabled(),
                autofillHints: widget.autofillHints,
                contextMenuBuilder: pasteMenu,
                onSubmitted: widget.onSubmitted == null
                    ? null
                    : (_) => widget.onSubmitted!(),
                style: widget.mono && !hidden
                    ? AppTheme.mono.copyWith(
                        fontSize: 16,
                        height: 1.5,
                        color: theme.colorScheme.onSurface,
                      )
                    : theme.textTheme.bodyLarge,
                decoration: InputDecoration(
                  hintText: widget.hint,
                  error: switch (widget.error) {
                    null => null,
                    final error => _FieldError(error),
                  },
                  // The border and the message show the error, not the buttons.
                  suffixIconColor: theme.colorScheme.onSurfaceVariant,
                  suffixIcon: !widget.secret && widget.trailing == null
                      ? null
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ?widget.trailing,
                            if (widget.secret)
                              IconButton(
                                tooltip: hidden ? 'Show $label' : 'Hide $label',
                                icon: Icon(
                                  hidden
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                  size: 20,
                                ),
                                onPressed: () =>
                                    setState(() => _shown = !_shown),
                              ),
                          ],
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FieldError extends StatelessWidget {
  const _FieldError(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.error_outline_rounded,
            size: 16,
            color: theme.colorScheme.error,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Copying with a keyboard would skip the sensitive mark and the timer.
final Map<Type, Action<Intent>> noCopying = {
  CopySelectionTextIntent: CallbackAction<CopySelectionTextIntent>(
    onInvoke: (_) => null,
  ),
};

/// Paste and Select all, but no Copy, Cut, Share, Translate or other app's
/// actions.
Widget pasteMenu(BuildContext context, EditableTextState field) {
  final items = [
    for (final item in field.contextMenuButtonItems)
      if (item.type == ContextMenuButtonType.paste ||
          item.type == ContextMenuButtonType.selectAll)
        item,
  ];
  if (items.isEmpty) return const SizedBox.shrink();
  return AdaptiveTextSelectionToolbar.buttonItems(
    anchors: field.contextMenuAnchors,
    buttonItems: items,
  );
}

/// Two fields for a new password, with live guidance. Reports through [onChanged]
/// whether the password is acceptable and typed the same twice.
class NewPasswordFields extends StatefulWidget {
  const NewPasswordFields({
    super.key,
    required this.vault,
    required this.label,
    required this.controller,
    required this.onChanged,
    this.autofocus = false,
  });

  final VaultController vault;
  final String label;
  final TextEditingController controller;
  final ValueChanged<bool> onChanged;
  final bool autofocus;

  @override
  State<NewPasswordFields> createState() => _NewPasswordFieldsState();
}

class _NewPasswordFieldsState extends State<NewPasswordFields> {
  final _again = TextEditingController();
  PasswordVerdict? _verdict;
  String _checked = '';

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_check);
    _again.addListener(_report);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_check);
    _again.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final text = widget.controller.text;
    if (text == _checked) return; // Only the cursor moved.
    _checked = text;
    _report();
    try {
      final verdict = await widget.vault.api.checkPassword(text);
      if (mounted && _checked == text) {
        setState(() => _verdict = verdict);
        _report();
      }
    } on VaultFailure {
      // Checked again by the vault itself when saving.
    }
  }

  void _report() {
    final verdict = _verdict;
    widget.onChanged(
      verdict != null &&
          verdict.problem == null &&
          widget.controller.text == _checked &&
          _again.text == _checked,
    );
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final verdict = _checked.isEmpty ? null : _verdict;
    final (message, bad) = switch (verdict?.problem) {
      _ when verdict == null => ('At least 15 characters.', false),
      'short' => ('${verdict.length} of at least 15 characters.', false),
      'long' => ('That’s longer than Cliply can use.', true),
      'common' => (
        'This is on lists of common passwords. Try four or five unrelated '
            'words.',
        true,
      ),
      'pattern' => (
        'This follows a pattern that’s easy to guess. Try four or five '
            'unrelated words.',
        true,
      ),
      _ => (
        switch (verdict.score) {
          2 => 'Acceptable. A longer one is safer.',
          3 => 'Good.',
          _ => 'Strong.',
        },
        false,
      ),
    };
    final filled = verdict == null || verdict.length == 0 ? 0 : verdict.score;
    final colour = verdict?.problem != null
        ? (bad ? scheme.error : scheme.outline)
        : AppTheme.success(context);
    final mismatch =
        _again.text.isNotEmpty &&
        !widget.controller.text.startsWith(_again.text);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        VaultTextField(
          label: widget.label,
          controller: widget.controller,
          secret: true,
          mono: true,
          autofocus: widget.autofocus,
          autofillHints: const [AutofillHints.newPassword],
        ),
        ExcludeSemantics(
          child: Row(
            children: [
              for (var i = 0; i < 4; i++)
                Expanded(
                  child: Container(
                    height: 4,
                    margin: EdgeInsets.only(right: i == 3 ? 0 : 4),
                    decoration: BoxDecoration(
                      color: i < filled
                          ? colour
                          : scheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 14),
          child: Semantics(
            liveRegion: bad,
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: bad ? scheme.error : null,
              ),
            ),
          ),
        ),
        VaultTextField(
          label: 'Type it again',
          toggleLabel: 'repeated password',
          controller: _again,
          secret: true,
          mono: true,
          action: TextInputAction.done,
          autofillHints: const [AutofillHints.newPassword],
          error: mismatch ? 'This doesn’t match the first one.' : null,
        ),
      ],
    );
  }
}

/// Asks for the master password and keeps asking until [action] works or the
/// person gives up. Returns whether it worked.
Future<bool> confirmWithPassword(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  required Future<void> Function(String password) action,
}) async =>
    await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (_) => _PasswordDialog(title, message, confirmLabel, action),
    ) ??
    false;

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog(
    this.title,
    this.message,
    this.confirmLabel,
    this.action,
  );
  final String title;
  final String message;
  final String confirmLabel;
  final Future<void> Function(String password) action;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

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

  Future<void> _submit() async {
    if (_busy || _password.text.isEmpty) return;
    setState(() => _busy = true);
    try {
      await widget.action(_password.text);
      if (mounted) Navigator.pop(context, true);
    } on VaultFailure catch (e) {
      if (!mounted) return;
      _password.clear();
      setState(() {
        _busy = false;
        _error = switch (e.reason) {
          'cancelled' || 'use_password' => 'Cancelled. Nothing was changed.',
          'unsupported' =>
            'This phone can’t protect a key well enough for this. Keep using '
                'your master password.',
          _ => e.message,
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AutofillGroup(
      onDisposeAction: AutofillContextAction.cancel,
      child: _dialog(context),
    ),
  );

  Widget _dialog(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.message),
        const SizedBox(height: Space.l),
        VaultTextField(
          label: 'Master password',
          controller: _password,
          secret: true,
          autofocus: true,
          action: TextInputAction.done,
          autofillHints: const [AutofillHints.password],
          error: _error,
          onSubmitted: _submit,
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _busy || _password.text.isEmpty ? null : _submit,
        child: BusyLabel(widget.confirmLabel, busy: _busy),
      ),
    ],
  );
}

/// A button label that turns into a spinner without changing its width.
class BusyLabel extends StatelessWidget {
  const BusyLabel(this.text, {super.key, required this.busy});
  final String text;
  final bool busy;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      Visibility.maintain(
        visible: !busy,
        child: Text(text, textAlign: TextAlign.center),
      ),
      if (busy)
        SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            semanticsLabel: 'Working',
            color: DefaultTextStyle.of(context).style.color,
          ),
        ),
    ],
  );
}

/// Counts down to clearing a copied secret. Only promises what Android allows:
/// Cliply can check the clipboard only while it is in front.
class ClipStrip extends StatefulWidget {
  const ClipStrip(this.vault, {super.key});
  final VaultController vault;

  @override
  State<ClipStrip> createState() => _ClipStripState();
}

class _ClipStripState extends State<ClipStrip> {
  Timer? _timer;
  final Stopwatch _since = Stopwatch();

  /// Clearing takes a moment. After this, it hasn't worked.
  static const _grace = Duration(seconds: 3);

  @override
  void initState() {
    super.initState();
    widget.vault.clip.addListener(_restart);
    _restart();
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.vault.clip.removeListener(_restart);
    super.dispose();
  }

  void _restart() {
    _timer?.cancel();
    _since
      ..reset()
      ..start();
    if (widget.vault.clip.value != null) {
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    }
    if (mounted) setState(() {});
  }

  void _tick() {
    setState(() {});
    final clip = widget.vault.clip.value;
    if (clip == null || _since.elapsed >= clip.left + _grace) _timer?.cancel();
  }

  Future<void> _clear() async {
    late final ClearOutcome outcome;
    final done = await guardVault(
      context,
      () async => outcome = await widget.vault.api.clearClip(),
    );
    if (!done || !mounted) return;
    if (outcome == ClearOutcome.none) widget.vault.clip.value = null;
    showMessage(context, switch (outcome) {
      ClearOutcome.cleared => 'Clipboard cleared',
      ClearOutcome.replaced =>
        'Your copy was already gone, so the clipboard was left alone.',
      ClearOutcome.unknown =>
        'Android didn’t let Cliply check the clipboard, so your copy may '
            'still be there. Copy something else to replace it.',
      ClearOutcome.failed =>
        'Your copy is still there. Copy something else to replace it.',
      ClearOutcome.none => 'No copy is waiting to be cleared.',
    });
  }

  @override
  Widget build(BuildContext context) {
    final clip = widget.vault.clip.value;
    if (clip == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final left = clip.left - _since.elapsed;
    final seconds = (left.inMilliseconds / 1000).ceil();
    final share = clip.total == Duration.zero
        ? 0.0
        : (left.inMilliseconds / clip.total.inMilliseconds).clamp(0.0, 1.0);
    return ColoredBox(
      color: scheme.primaryContainer,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: LinearProgressIndicator(
              value: share,
              minHeight: 2,
              backgroundColor: Colors.transparent,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: Space.l, right: Space.xs),
            child: Row(
              children: [
                Icon(
                  Icons.timer_outlined,
                  size: 18,
                  color: scheme.onPrimaryContainer,
                ),
                const SizedBox(width: Space.s),
                Expanded(
                  child: Text(
                    seconds > 0
                        ? 'Clears in $seconds s while Cliply is open'
                        : left > -_grace
                        ? 'Clearing the clipboard…'
                        : 'Not cleared: your copy may still be there',
                    // Read once, not every second.
                    semanticsLabel: left > -_grace
                        ? 'The copy is cleared after ${clip.total.inSeconds} '
                              'seconds while Cliply is open'
                        : null,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ),
                TextButton(onPressed: _clear, child: const Text('Clear now')),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

extension VaultTypeLook on VaultType {
  String get label => switch (this) {
    VaultType.login => 'Login',
    VaultType.wifi => 'Wi-Fi',
    VaultType.text => 'Private text',
  };

  String get noun => switch (this) {
    VaultType.login => 'login',
    VaultType.wifi => 'Wi-Fi',
    VaultType.text => 'private text',
  };

  IconData get icon => switch (this) {
    VaultType.login => Icons.key_outlined,
    VaultType.wifi => Icons.wifi_rounded,
    VaultType.text => Icons.notes_rounded,
  };
}

String capitalise(String text) => text[0].toUpperCase() + text.substring(1);
