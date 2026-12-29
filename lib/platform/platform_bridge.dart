import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Text another app sent through the Android share sheet.
class SharedText {
  const SharedText({this.text, this.subject, this.error});
  final String? text;
  final String? subject;

  /// A user-facing reason the share could not be used.
  final String? error;
}

enum ExportResult { saved, cancelled }

class PlatformFailure implements Exception {
  const PlatformFailure(this.message);

  /// Safe to show to the user.
  final String message;
}

/// Thin wrapper over the app's own Android channel (see `MainActivity.kt`).
/// Using the system share sheet, browser and document picker directly means no
/// plugins and no permissions.
class PlatformBridge {
  PlatformBridge() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'shareReceived') onShareReceived?.call();
    });
  }

  static const MethodChannel _channel = MethodChannel('cliply/platform');

  VoidCallback? onShareReceived;

  /// Returns each waiting share once, oldest first, then null.
  Future<SharedText?> takeSharedText() async {
    try {
      final data = await _channel.invokeMapMethod<String, Object?>('takeShare');
      if (data == null) return null;
      return SharedText(
        text: data['text'] as String?,
        subject: data['subject'] as String?,
        error: data['error'] as String?,
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> shareText(String text) =>
      _run('shareText', {'text': text}, 'Couldn’t open the share sheet.');

  Future<void> openLink(Uri uri) => _run('openLink', {
    'url': uri.toString(),
  }, 'No app on this device can open this link.');

  Future<ExportResult> exportFile(String name, Uint8List bytes) async {
    final saved = await _run<bool>('exportFile', {
      'name': name,
      'bytes': bytes,
    }, 'The backup couldn’t be saved. Try another location.');
    return saved == true ? ExportResult.saved : ExportResult.cancelled;
  }

  /// Returns null if the user cancelled.
  Future<Uint8List?> pickFile() =>
      _run<Uint8List>('pickFile', null, 'The file couldn’t be read.');

  /// Whether Android shows its own message after a copy (Android 13 and later).
  static Future<bool> systemConfirmsCopy() async {
    try {
      return await _channel.invokeMethod<bool>('systemConfirmsCopy') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Whether the app that filled the clipboard marked it as sensitive. Looks
  /// only at the mark, not at the text.
  static Future<bool> clipboardHoldsSecret() async {
    try {
      return await _channel.invokeMethod<bool>('clipboardHoldsSecret') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Matches Android's own surfaces to the theme: the navigation bar now, and the
  /// launch screen from the next start (Android 12 and later).
  Future<void> applyAppearance({
    required ThemeMode mode,
    required bool dark,
    required Color background,
  }) async {
    try {
      await _channel.invokeMethod<void>('applyAppearance', {
        'mode': mode.name,
        'dark': dark,
        'background': background.toARGB32(),
      });
    } catch (_) {
      // Cosmetic only.
    }
  }

  Future<String?> appVersion() async {
    try {
      return await _channel.invokeMethod<String>('appVersion');
    } catch (_) {
      return null;
    }
  }

  Future<T?> _run<T>(String method, Object? arguments, String fallback) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (e) {
      throw PlatformFailure(
        e.code == 'user' ? e.message ?? fallback : fallback,
      );
    } on MissingPluginException {
      throw PlatformFailure(fallback);
    }
  }
}
