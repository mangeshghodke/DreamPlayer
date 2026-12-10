import 'package:flutter/material.dart';

class AppTheme {
  /// The original violet, kept as the default when no accent is chosen.
  static const Color defaultSeed = Color(0xFF7C4DFF);

  static ThemeData dark({Color seed = defaultSeed}) {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: Brightness.dark,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: const Color(0xFF0E0E11),
      // Focus/hover wash for the plain Material rows (SwitchListTile,
      // ListTile, ListTile-based sheets) that do NOT use TvFocusWrap. Without
      // this they fall back to the Material default (white 12% on a dark
      // scheme) - a bland grey that ignores the app's accent (user report
      // 2026-12-10: "some of the submenus focus highlight color is simple
      // bland color not app ui color"). TvFocusWrap uses the same primary tint
      // at 30%, so the rail and the submenu rows now read as one highlight.
      focusColor: colorScheme.primary.withValues(alpha: 0.3),
      hoverColor: colorScheme.primary.withValues(alpha: 0.12),
      highlightColor: colorScheme.primary.withValues(alpha: 0.10),
      splashColor: Colors.transparent,
      appBarTheme: AppBarTheme(
        backgroundColor: const Color(0xFF0E0E11),
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: colorScheme.onSurface,
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: const Color(0xFF16161A),
        indicatorColor: colorScheme.primaryContainer,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      ),
      searchBarTheme: const SearchBarThemeData(
        backgroundColor: WidgetStatePropertyAll(Color(0xFF1C1C21)),
        elevation: WidgetStatePropertyAll(0),
        hintStyle: WidgetStatePropertyAll(
          TextStyle(color: Color(0xFF8A8A93)),
        ),
      ),
      cardTheme: CardThemeData(
        color: const Color(0xFF16161A),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: colorScheme.onSurfaceVariant,
      ),
      dividerTheme: const DividerThemeData(
        color: Color(0xFF232329),
      ),
    );
  }
}
