import 'package:cliply/data/app_prefs.dart';
import 'package:cliply/data/clip_store.dart';
import 'package:cliply/pages/home_page.dart';
import 'package:cliply/pages/storage_error_page.dart';
import 'package:cliply/platform/platform_bridge.dart';
import 'package:cliply/theme/app_theme.dart';
import 'package:cliply/vault/vault_entry_point.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hive/hive.dart';
import 'package:path_provider/path_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Inter',
    ], await rootBundle.loadString('assets/fonts/Inter-OFL.txt'));
    yield LicenseEntryWithLineBreaks([
      'Bouncy Castle',
      'SecLists',
    ], await rootBundle.loadString('assets/licences/vault.txt'));
  });

  String? directory;
  ClipStore? store;
  var prefs = AppPrefs(null);
  try {
    directory = (await getApplicationDocumentsDirectory()).path;
    Hive.init(directory);
    final opening = AppPrefs.open(directory);
    store = await ClipStore.open();
    prefs = await opening;
  } catch (_) {
    // Handled by the storage error page. Nothing is deleted or replaced here.
  }
  runApp(
    CliplyApp(
      store: store,
      prefs: prefs,
      platform: PlatformBridge(),
      storageDirectory: directory,
    ),
  );
}

class CliplyApp extends StatefulWidget {
  const CliplyApp({
    super.key,
    required this.store,
    required this.prefs,
    required this.platform,
    this.storageDirectory,
    this.vault,
  });

  /// Null when the clip database could not be opened.
  final ClipStore? store;
  final AppPrefs prefs;
  final PlatformBridge platform;
  final String? storageDirectory;

  /// Replaced in tests.
  final VaultController? vault;

  @override
  State<CliplyApp> createState() => _CliplyAppState();
}

class _CliplyAppState extends State<CliplyApp> {
  late ClipStore? _store = widget.store;
  late final VaultController _vault = widget.vault ?? VaultController();

  @override
  Widget build(BuildContext context) {
    final store = _store;
    return ListenableBuilder(
      listenable: widget.prefs,
      builder: (context, home) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Cliply',
        color: AppTheme.brandViolet,
        builder: (context, child) => _SystemAppearance(
          mode: widget.prefs.themeMode,
          platform: widget.platform,
          child: child!,
        ),
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: widget.prefs.themeMode,
        home: home,
      ),
      child: store == null
          ? StorageErrorPage(
              directory: widget.storageDirectory,
              onOpened: (store) => setState(() => _store = store),
            )
          : HomePage(
              store: store,
              prefs: widget.prefs,
              platform: widget.platform,
              vault: _vault,
            ),
    );
  }
}

/// Keeps Android's own surfaces in step with the theme on screen.
class _SystemAppearance extends StatefulWidget {
  const _SystemAppearance({
    required this.mode,
    required this.platform,
    required this.child,
  });

  final ThemeMode mode;
  final PlatformBridge platform;
  final Widget child;

  @override
  State<_SystemAppearance> createState() => _SystemAppearanceState();
}

class _SystemAppearanceState extends State<_SystemAppearance> {
  (ThemeMode, bool)? _applied;

  @override
  Widget build(BuildContext context) {
    // The target theme, not the frames in between while it fades.
    final dark = switch (widget.mode) {
      ThemeMode.light => false,
      ThemeMode.dark => true,
      ThemeMode.system =>
        MediaQuery.platformBrightnessOf(context) == Brightness.dark,
    };
    if (_applied != (widget.mode, dark)) {
      _applied = (widget.mode, dark);
      // After the frame, so it never delays the first one.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.platform.applyAppearance(
          mode: widget.mode,
          dark: dark,
          background:
              (dark ? AppTheme.dark : AppTheme.light).scaffoldBackgroundColor,
        );
      });
    }
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // Status bar only; `applyAppearance` handles the navigation bar.
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        statusBarBrightness: dark ? Brightness.dark : Brightness.light,
      ),
      child: widget.child,
    );
  }
}
