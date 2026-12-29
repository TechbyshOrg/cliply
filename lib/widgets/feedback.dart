import 'package:cliply/platform/platform_bridge.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Shows a short message, replacing whatever is currently on screen.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showMessage(
  BuildContext context,
  String text, {
  SnackBarAction? action,
  Duration duration = const Duration(seconds: 2),
}) {
  final messenger = ScaffoldMessenger.of(context)..removeCurrentSnackBar();
  return messenger.showSnackBar(
    SnackBar(
      content: Text(text),
      action: action,
      duration: duration,
      persist: false,
      // A bar as wide as a tablet is hard to read and to reach.
      width: MediaQuery.sizeOf(context).width >= 600 ? 520 : null,
    ),
  );
}

void showError(BuildContext context, String text) =>
    showMessage(context, text, duration: const Duration(seconds: 5));

Future<bool> copyText(
  BuildContext context,
  String text, {
  String message = 'Copied',
}) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
  } catch (_) {
    // Android rejects text above roughly 1 MB.
    if (context.mounted) showError(context, 'Couldn’t copy this text.');
    return false;
  }
  HapticFeedback.lightImpact();
  // Android's own confirmation would cover ours.
  if (await PlatformBridge.systemConfirmsCopy()) return true;
  if (context.mounted) showMessage(context, message);
  return true;
}

/// Reads plain text only when the user asks for it. Returns null after telling
/// the user why nothing was pasted.
///
/// Text marked as a secret, by Private Vault or by a password app, is only read
/// after a warning, because clips aren't encrypted. [onSaveToVault] offers the
/// vault instead.
Future<String?> readClipboard(
  BuildContext context, {
  VoidCallback? onSaveToVault,
}) async {
  if (await PlatformBridge.clipboardHoldsSecret()) {
    if (!context.mounted) return null;
    switch (await _askAboutSecret(context, onSaveToVault != null)) {
      case _SecretChoice.vault:
        onSaveToVault!();
        return null;
      case _SecretChoice.clip:
        break;
      case null:
        return null;
    }
  }
  String? text;
  var failed = false;
  try {
    text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
  } catch (_) {
    failed = true;
  }
  if (text != null && text.isNotEmpty) return text;
  if (context.mounted) {
    showMessage(
      context,
      failed
          ? 'Couldn’t read the clipboard.'
          : 'There’s no text on the clipboard.',
    );
  }
  return null;
}

enum _SecretChoice { vault, clip }

Future<_SecretChoice?> _askAboutSecret(BuildContext context, bool offerVault) =>
    showDialog<_SecretChoice>(
      context: context,
      builder: (context) {
        void choose([_SecretChoice? choice]) => Navigator.pop(context, choice);
        return AlertDialog(
          scrollable: true,
          title: const Text('This looks like a secret'),
          content: Text(
            'The app it was copied from marked this text as sensitive. Clips '
            'aren’t encrypted${offerVault ? ', so save it in Private Vault '
                      'instead.' : '. Private Vault is a safer place for it.'}',
          ),
          actions: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (offerVault)
                  FilledButton(
                    onPressed: () => choose(_SecretChoice.vault),
                    child: const Text('Save to vault'),
                  ),
                TextButton(
                  onPressed: () => choose(_SecretChoice.clip),
                  child: const Text('Save in a normal clip anyway'),
                ),
                TextButton(onPressed: choose, child: const Text('Cancel')),
              ],
            ),
          ],
        );
      },
    );

/// Runs a platform action and reports its failure message, if any.
Future<T?> guardPlatform<T>(
  BuildContext context,
  Future<T> Function() action,
) async {
  try {
    return await action();
  } on PlatformFailure catch (e) {
    if (context.mounted) showError(context, e.message);
    return null;
  }
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  bool destructive = false,
}) async {
  final scheme = Theme.of(context).colorScheme;
  final result = await showDialog<bool>(
    context: context,
    useRootNavigator: false, // Inside the vault, it must close with the vault.
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(cancelLabel),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: scheme.error,
                  foregroundColor: scheme.onError,
                )
              : null,
          onPressed: () => Navigator.pop(context, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}
