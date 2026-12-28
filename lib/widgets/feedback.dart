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
Future<String?> readClipboard(BuildContext context) async {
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
