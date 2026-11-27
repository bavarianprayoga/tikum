import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

abstract final class TikumColors {
  static const canvas = Color(0xFF0A0200);
  static const surface = Color(0xFF1F1F1F);
  static const surfaceMuted = Color(0xFF2C2B29);
  static const ink = Color(0xFFF3EFE0);
  static const inkMuted = Color(0xFFB3B1A6);
  static const inkSubtle = Color(0xFF7E7D76);
  static const onInk = Color(0xFF1F1F1F);
  static const onColor = Color(0xFFF3EFE0);
  static const border = Color(0xFF353432);
  static const borderStrong = Color(0xFF55534E);
  static const accent = Color(0xFF613DC1);
  static const alert = Color(0xFFD7263D);
  static const alertSubtle = Color(0xFF3A1D20);
  static const scrim = Color(0x99000000); // black 60%

  static const _sports = Color(0xFF6D9E88);
  static const _games = Color(0xFF9366AB);
  static const _automotive = Color(0xFFD05353);
  static const _foodDrinks = Color(0xFF4A86C5);
  static const _entertainment = Color(0xFFCFAC59);
  static const _creativeLearning = Color(0xFFC46A95);
  static const _others = Color(0xFF7D7A74);

  /// Category colour by `categories.slug`. Unknown slug -> others.
  static Color category(String slug) {
    switch (slug) {
      case 'sports':
        return _sports;
      case 'games':
        return _games;
      case 'automotive':
        return _automotive;
      case 'food_drinks':
        return _foodDrinks;
      case 'entertainment':
        return _entertainment;
      case 'creative_learning':
        return _creativeLearning;
      default:
        return _others;
    }
  }
}

abstract final class TikumFonts {
  static const sans = 'Plus Jakarta Sans';
  static const condensed = 'Barlow Condensed';
  static const mono = 'Roboto Mono';
}

/// Text styles. Colour defaults to TikumColors.ink; callers use copyWith(color: ...).
abstract final class TikumText {
  static const title24 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 24,
    fontWeight: FontWeight.w600,
    color: TikumColors.ink,
  );
  static const title20 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 20,
    fontWeight: FontWeight.w600,
    color: TikumColors.ink,
  );
  static const title18Bold = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 18,
    fontWeight: FontWeight.w700,
    color: TikumColors.ink,
  );
  static const title18 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 18,
    fontWeight: FontWeight.w600,
    color: TikumColors.ink,
  );
  static const title16Bold = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 16,
    fontWeight: FontWeight.w700,
    color: TikumColors.ink,
  );
  static const title16 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 16,
    fontWeight: FontWeight.w600,
    color: TikumColors.ink,
  );
  static const body15 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 15,
    fontWeight: FontWeight.w400,
    color: TikumColors.ink,
  );
  static const body15Medium = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 15,
    fontWeight: FontWeight.w500,
    color: TikumColors.ink,
  );
  static const body15SemiBold = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 15,
    fontWeight: FontWeight.w600,
    color: TikumColors.ink,
  );
  static const body14 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 14,
    fontWeight: FontWeight.w400,
    color: TikumColors.ink,
  );
  static const body14Medium = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 14,
    fontWeight: FontWeight.w500,
    color: TikumColors.ink,
  );
  static const body14SemiBold = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 14,
    fontWeight: FontWeight.w600,
    color: TikumColors.ink,
  );
  static const body13 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 13,
    fontWeight: FontWeight.w400,
    color: TikumColors.ink,
  );
  static const body13Medium = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 13,
    fontWeight: FontWeight.w500,
    color: TikumColors.ink,
  );
  static const body13SemiBold = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 13,
    fontWeight: FontWeight.w600,
    color: TikumColors.ink,
  );
  static const body12 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 12,
    fontWeight: FontWeight.w400,
    color: TikumColors.ink,
  );
  static const body12Medium = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 12,
    fontWeight: FontWeight.w500,
    color: TikumColors.ink,
  );
  static const body12SemiBold = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 12,
    fontWeight: FontWeight.w600,
    color: TikumColors.ink,
  );
  static const body11 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 11,
    fontWeight: FontWeight.w400,
    color: TikumColors.ink,
  );
  static const body11Bold = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 11,
    fontWeight: FontWeight.w700,
    height: 14 / 11,
    color: TikumColors.ink,
  );
  static const tag12 = TextStyle(
    fontFamily: TikumFonts.condensed,
    fontSize: 12,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.72,
    color: TikumColors.ink,
  );
  static const tag11 = TextStyle(
    fontFamily: TikumFonts.condensed,
    fontSize: 11,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.66,
    color: TikumColors.ink,
  );
  static const mono12 = TextStyle(
    fontFamily: TikumFonts.mono,
    fontSize: 12,
    fontWeight: FontWeight.w400,
    color: TikumColors.ink,
  );
  static const mono11 = TextStyle(
    fontFamily: TikumFonts.mono,
    fontSize: 11,
    fontWeight: FontWeight.w400,
    color: TikumColors.ink,
  );
}

/// Dark app theme used by MaterialApp.
ThemeData tikumTheme() {
  const scheme = ColorScheme.dark(
    primary: TikumColors.accent,
    onPrimary: TikumColors.onColor,
    secondary: TikumColors.accent,
    onSecondary: TikumColors.onColor,
    surface: TikumColors.surface,
    onSurface: TikumColors.ink,
    error: TikumColors.alert,
    onError: TikumColors.onColor,
  );
  final base = ThemeData(
    brightness: Brightness.dark,
    fontFamily: TikumFonts.sans,
  );
  return ThemeData(
    brightness: Brightness.dark,
    fontFamily: TikumFonts.sans,
    scaffoldBackgroundColor: TikumColors.canvas,
    colorScheme: scheme,
    textTheme: base.textTheme.apply(
      bodyColor: TikumColors.ink,
      displayColor: TikumColors.ink,
      fontFamily: TikumFonts.sans,
    ),
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: TikumColors.accent,
      selectionHandleColor: TikumColors.accent,
      selectionColor: Color(0x66613DC1),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: TikumColors.canvas,
      foregroundColor: TikumColors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      systemOverlayStyle: SystemUiOverlayStyle.light,
    ),
    dividerTheme: const DividerThemeData(color: TikumColors.border),
  );
}
