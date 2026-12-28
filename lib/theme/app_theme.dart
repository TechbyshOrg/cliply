import 'package:cliply/models/clip_type.dart';
import 'package:flutter/material.dart';

abstract final class AppTheme {
  static const String fontFamily = 'Inter';

  /// Resolves to the device's own monospace font, so nothing is bundled.
  static const String monoFamily = 'monospace';

  static final ThemeData light = _build(
    const ColorScheme(
      brightness: Brightness.light,
      primary: Color(0xFF5B4BE8),
      onPrimary: Colors.white,
      primaryContainer: Color(0xFFE9E6FF),
      onPrimaryContainer: Color(0xFF33259E),
      secondary: Color(0xFF5B4BE8),
      onSecondary: Colors.white,
      secondaryContainer: Color(0xFFE9E6FF),
      onSecondaryContainer: Color(0xFF33259E),
      error: Color(0xFFBA1A1A),
      onError: Colors.white,
      errorContainer: Color(0xFFFFE5E2),
      onErrorContainer: Color(0xFF7A0E10),
      surface: Colors.white,
      onSurface: Color(0xFF1A1A1F),
      onSurfaceVariant: Color(0xFF5C5A68),
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: Color(0xFFF8F7FA),
      surfaceContainer: Colors.white,
      surfaceContainerHigh: Colors.white,
      surfaceContainerHighest: Color(0xFFF0EEF5),
      outline: Color(0xFF868393),
      outlineVariant: Color(0xFFE2E0E9),
      inverseSurface: Color(0xFF2B2A33),
      onInverseSurface: Color(0xFFF4F3F8),
      inversePrimary: Color(0xFFB9AEFF),
    ),
  );

  static final ThemeData dark = _build(
    const ColorScheme(
      brightness: Brightness.dark,
      primary: Color(0xFFA79CFF),
      onPrimary: Color(0xFF1B1249),
      primaryContainer: Color(0xFF332B66),
      onPrimaryContainer: Color(0xFFE2DDFF),
      secondary: Color(0xFFA79CFF),
      onSecondary: Color(0xFF1B1249),
      secondaryContainer: Color(0xFF332B66),
      onSecondaryContainer: Color(0xFFE2DDFF),
      error: Color(0xFFFFB4AB),
      onError: Color(0xFF5F1412),
      errorContainer: Color(0xFF5C1F1D),
      onErrorContainer: Color(0xFFFFDAD6),
      surface: Color(0xFF1B1B20),
      onSurface: Color(0xFFF3F3F5),
      onSurfaceVariant: Color(0xFFB1AFBF),
      surfaceContainerLowest: Color(0xFF0E0E10),
      surfaceContainerLow: Color(0xFF121214),
      surfaceContainer: Color(0xFF222228),
      surfaceContainerHigh: Color(0xFF26262D),
      surfaceContainerHighest: Color(0xFF2B2B33),
      outline: Color(0xFF7F7D8C),
      outlineVariant: Color(0xFF33333D),
      inverseSurface: Color(0xFFE8E6EF),
      onInverseSurface: Color(0xFF24232B),
      inversePrimary: Color(0xFF5B4BE8),
    ),
  );

  static ThemeData _build(ColorScheme scheme) {
    final radius = BorderRadius.circular(12);
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: scheme.surfaceContainerLow,
    );
    return base.copyWith(
      textTheme: base.textTheme.copyWith(
        titleLarge: base.textTheme.titleLarge?.copyWith(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
        ),
        titleMedium: base.textTheme.titleMedium?.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
          height: 1.3,
        ),
        bodyLarge: base.textTheme.bodyLarge?.copyWith(
          letterSpacing: 0,
          height: 1.5,
        ),
        bodyMedium: base.textTheme.bodyMedium?.copyWith(
          letterSpacing: 0,
          height: 1.45,
        ),
        bodySmall: base.textTheme.bodySmall?.copyWith(
          letterSpacing: 0,
          color: scheme.onSurfaceVariant,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surfaceContainerLow,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      chipTheme: ChipThemeData(
        showCheckmark: false,
        backgroundColor: scheme.surface,
        selectedColor: scheme.primary,
        side: BorderSide(color: scheme.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 48),
          shape: RoundedRectangleBorder(borderRadius: radius),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 48),
          side: BorderSide(color: scheme.outline),
          shape: RoundedRectangleBorder(borderRadius: radius),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surface,
        hintStyle: TextStyle(color: scheme.onSurfaceVariant),
        border: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
    );
  }

  static Color typeColor(BuildContext context, ClipType type) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    return switch (type) {
      ClipType.text => scheme.primary,
      ClipType.link => dark ? const Color(0xFF9CC2FF) : const Color(0xFF1D5FBF),
      ClipType.code => dark ? const Color(0xFF8FD6AE) : const Color(0xFF1E7446),
      ClipType.template =>
        dark ? const Color(0xFFFFBC8F) : const Color(0xFFA24A12),
    };
  }

  static Color favoriteColor(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFFFFC94A)
      : const Color(0xFFA86A00);

  static const TextStyle mono = TextStyle(
    fontFamily: monoFamily,
    fontFamilyFallback: ['Courier New', 'Courier'],
    letterSpacing: 0,
  );
}
