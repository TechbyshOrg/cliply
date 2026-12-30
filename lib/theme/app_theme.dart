import 'package:cliply/models/clip_type.dart';
import 'package:flutter/material.dart';

/// Spacing steps, in multiples of 4 dp.
abstract final class Space {
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 24;
  static const double xxl = 32;

  /// Widest a column of text or controls gets on tablets.
  static const double readable = 720;
}

abstract final class Corner {
  static const double small = 8;
  static const double control = 12;
  static const double card = 14;
  static const double sheet = 20;
}

abstract final class AppTheme {
  static const String fontFamily = 'Inter';

  /// Resolves to the device's own monospace font, so nothing is bundled.
  static const String monoFamily = 'monospace';

  static const Color brandViolet = Color(0xFF604CF6);

  // Surface roles, from back to front:
  //   surfaceContainerLow      page (also `cliply_background` in Android res)
  //   surface                  cards and the editor
  //   surfaceContainerHigh     sheets, dialogs and menus
  //   surfaceContainerHighest  search, inputs and selector tracks
  static final ThemeData light = _build(
    const ColorScheme(
      brightness: Brightness.light,
      primary: Color(0xFF5B4BE8),
      onPrimary: Colors.white,
      primaryContainer: Color(0xFFECE9FF),
      onPrimaryContainer: Color(0xFF3F2FC4),
      secondary: Color(0xFF5B4BE8),
      onSecondary: Colors.white,
      secondaryContainer: Color(0xFFECE9FF),
      onSecondaryContainer: Color(0xFF3F2FC4),
      error: Color(0xFFB3261E),
      onError: Colors.white,
      errorContainer: Color(0xFFFCE8E6),
      onErrorContainer: Color(0xFF7A0E10),
      surface: Colors.white,
      onSurface: Color(0xFF1B1B21),
      onSurfaceVariant: Color(0xFF5D5C68),
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: Color(0xFFF7F7FA),
      surfaceContainer: Colors.white,
      surfaceContainerHigh: Colors.white,
      surfaceContainerHighest: Color(0xFFEDEDF2),
      outline: Color(0xFF8A8895),
      outlineVariant: Color(0xFFE4E3EA),
      inverseSurface: Color(0xFF2A2A31),
      onInverseSurface: Color(0xFFF5F4F8),
      inversePrimary: Color(0xFFBDB4FF),
    ),
  );

  static final ThemeData dark = _build(
    const ColorScheme(
      brightness: Brightness.dark,
      primary: Color(0xFFA79CFF),
      onPrimary: Color(0xFF1B1249),
      primaryContainer: Color(0xFF2E2A4D),
      onPrimaryContainer: Color(0xFFCFC9FF),
      secondary: Color(0xFFA79CFF),
      onSecondary: Color(0xFF1B1249),
      secondaryContainer: Color(0xFF2E2A4D),
      onSecondaryContainer: Color(0xFFCFC9FF),
      error: Color(0xFFFFB4AB),
      onError: Color(0xFF5F1412),
      errorContainer: Color(0xFF4F201E),
      onErrorContainer: Color(0xFFFFDAD6),
      surface: Color(0xFF1C1C21),
      onSurface: Color(0xFFF1F0F5),
      onSurfaceVariant: Color(0xFFABA9B7),
      surfaceContainerLowest: Color(0xFF0E0E10),
      surfaceContainerLow: Color(0xFF131316),
      surfaceContainer: Color(0xFF222228),
      surfaceContainerHigh: Color(0xFF25252B),
      surfaceContainerHighest: Color(0xFF26262C),
      outline: Color(0xFF7D7B89),
      outlineVariant: Color(0xFF2D2D34),
      // Messages stay dark here: a near-white bar glares at night.
      inverseSurface: Color(0xFF36363F),
      onInverseSurface: Color(0xFFF1F0F5),
      inversePrimary: Color(0xFFBDB4FF),
    ),
  );

  static ThemeData _build(ColorScheme scheme) {
    final control = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Corner.control),
    );
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: scheme.surfaceContainerLow,
    );
    TextStyle type(
      double size,
      FontWeight weight,
      double height, {
      double spacing = 0,
      Color? color,
    }) => TextStyle(
      fontFamily: fontFamily,
      fontSize: size,
      fontWeight: weight,
      height: height,
      letterSpacing: spacing,
      color: color ?? scheme.onSurface,
    );
    final text = base.textTheme.copyWith(
      // Application title, and headings on otherwise empty screens.
      titleLarge: type(20, FontWeight.w700, 1.25, spacing: -0.4),
      // Page, sheet and dialog titles.
      titleMedium: type(18, FontWeight.w600, 1.3, spacing: -0.2),
      // Clip titles.
      titleSmall: type(15, FontWeight.w600, 1.35, spacing: -0.1),
      // Writing and reading.
      bodyLarge: type(16, FontWeight.w400, 1.5),
      // Clip previews and explanations.
      bodyMedium: type(14, FontWeight.w400, 1.45),
      // Metadata and supporting text.
      bodySmall: type(
        12.5,
        FontWeight.w400,
        1.4,
        color: scheme.onSurfaceVariant,
      ),
      // Buttons.
      labelLarge: type(14, FontWeight.w600, 1.3),
      // Section headings, field labels and filters.
      labelMedium: type(13, FontWeight.w600, 1.3),
    );
    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(Corner.control),
          borderSide: BorderSide(color: color, width: width),
        );

    return base.copyWith(
      textTheme: text,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surfaceContainerLow,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleSpacing: Space.xs,
        titleTextStyle: text.titleMedium,
        iconTheme: IconThemeData(size: 22, color: scheme.onSurface),
        actionsIconTheme: IconThemeData(
          size: 22,
          color: scheme.onSurfaceVariant,
        ),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: Space.l),
        iconColor: scheme.onSurfaceVariant,
        titleTextStyle: type(15, FontWeight.w500, 1.35),
        subtitleTextStyle: type(
          13,
          FontWeight.w400,
          1.4,
          color: scheme.onSurfaceVariant,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.primaryContainer,
        side: BorderSide.none,
        labelStyle: text.labelMedium?.copyWith(
          color: scheme.onPrimaryContainer,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corner.small),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 48),
          // The height only matters when large text needs a second line.
          padding: const EdgeInsets.symmetric(
            horizontal: Space.l,
            vertical: 10,
          ),
          textStyle: text.labelLarge,
          shape: control,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 48),
          padding: const EdgeInsets.symmetric(
            horizontal: Space.l,
            vertical: 10,
          ),
          foregroundColor: scheme.onSurface,
          iconColor: scheme.onSurfaceVariant,
          textStyle: text.labelLarge,
          side: BorderSide(color: scheme.outlineVariant),
          shape: control,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: Space.m),
          textStyle: text.labelLarge,
          shape: control,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: scheme.outline,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(Corner.sheet),
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: text.titleMedium,
        contentTextStyle: text.bodyMedium?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corner.sheet),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        shadowColor: Colors.black38,
        labelTextStyle: WidgetStatePropertyAll(type(14, FontWeight.w500, 1.35)),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corner.control),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: type(
          14,
          FontWeight.w500,
          1.4,
          color: scheme.onInverseSurface,
        ),
        actionTextColor: scheme.inversePrimary,
        elevation: 2,
        shape: control,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHighest,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: Space.m,
          vertical: Space.m,
        ),
        hintStyle: TextStyle(color: scheme.onSurfaceVariant),
        border: border(Colors.transparent),
        enabledBorder: border(Colors.transparent),
        focusedBorder: border(scheme.primary, 1.5),
        errorBorder: border(scheme.error),
        focusedErrorBorder: border(scheme.error, 1.5),
      ),
    );
  }

  /// Small accents that tell clip types apart; never used for large areas.
  static Color typeColor(BuildContext context, ClipType type) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    return switch (type) {
      ClipType.text => scheme.onSurfaceVariant,
      ClipType.link => dark ? const Color(0xFF9CC2FF) : const Color(0xFF1D5FBF),
      ClipType.code => success(context),
      ClipType.template => scheme.primary,
    };
  }

  static Color success(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFF8FD6AE)
      : const Color(0xFF1E7446);

  static Color favoriteColor(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFFF2C14E)
      : const Color(0xFFB87700);

  static const TextStyle mono = TextStyle(
    fontFamily: monoFamily,
    fontFamilyFallback: ['Courier New', 'Courier'],
    letterSpacing: 0,
  );
}
