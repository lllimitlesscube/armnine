import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Formal academic iOS-native design tokens for Smart Study Vocab.
/// Separates surfaces cleanly into Editorial Light Paper (reading & library)
/// and Optical Matte Dark (camera viewfinder & photo canvas).
class AppTheme {
  // Editorial Light Paper tokens
  static const Color paperBackground = Color(0xFFF7F6F2);
  static const Color paperSurface = Color(0xFFFFFFFF);
  static const Color paperBorder = Color(0xFFE5E2DA);
  static const Color inkPrimary = Color(0xFF111827);
  static const Color inkSecondary = Color(0xFF5A606E);
  static const Color oxfordNavy = Color(0xFF1B365D);
  static const Color goldLight = Color(0xFF9A7418);
  static const Color destructive = Color(0xFFB91C1C);

  // Optical Matte Dark tokens (camera & photo viewport)
  static const Color opticalBlack = Color(0xFF000000);
  static const Color opticalSurface = Color(0xFF111317);
  static const Color opticalChrome = Color(0xE0121418);
  static const Color opticalBorder = Color(0x24FFFFFF);
  static const Color opticalInkPrimary = Color(0xFFF8FAFC);
  static const Color opticalInkSecondary = Color(0xFFA1A8B3);
  static const Color goldDark = Color(0xFFE8BE54);

  static const SystemUiOverlayStyle darkStatusBar = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
  );

  static const SystemUiOverlayStyle lightStatusBar = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
  );

  static ThemeData get lightTheme {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: paperBackground,
      colorScheme: const ColorScheme.light(
        primary: oxfordNavy,
        onPrimary: Colors.white,
        secondary: goldLight,
        onSecondary: Colors.white,
        surface: paperSurface,
        onSurface: inkPrimary,
        outline: paperBorder,
        error: destructive,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: paperBackground,
        foregroundColor: inkPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        systemOverlayStyle: lightStatusBar,
        titleTextStyle: TextStyle(
          color: inkPrimary,
          fontSize: 17,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
        ),
      ),
      dividerColor: paperBorder,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
    );
  }
}
