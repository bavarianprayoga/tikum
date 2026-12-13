import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The neutral colours that change between dark and light mode. Read them
/// with [TikumPaletteOf.colors] (`context.colors.ink`).
@immutable
class TikumPalette extends ThemeExtension<TikumPalette> {
  const TikumPalette({
    required this.canvas,
    required this.surface,
    required this.surfaceMuted,
    required this.ink,
    required this.inkMuted,
    required this.inkSubtle,
    required this.onInk,
    required this.border,
    required this.borderStrong,
    required this.alertSubtle,
    required this.accentOnInk,
    required this.accentText,
    required this.alertText,
  });

  /// Dark mode (the default).
  static const dark = TikumPalette(
    canvas: Color(0xFF0A0200),
    surface: Color(0xFF1F1F1F),
    surfaceMuted: Color(0xFF2C2B29),
    ink: Color(0xFFF3EFE0),
    inkMuted: Color(0xFFB3B1A6),
    inkSubtle: Color(0xFF7E7D76),
    onInk: Color(0xFF1F1F1F),
    border: Color(0xFF353432),
    borderStrong: Color(0xFF55534E),
    alertSubtle: Color(0xFF3A1D20),
    accentOnInk: Color(0xFF613DC1),
    accentText: Color(0xFFA98CF0),
    alertText: Color(0xFFF26B7A),
  );

  /// Light mode.
  static const light = TikumPalette(
    canvas: Color(0xFFF7F5EF),
    surface: Color(0xFFFFFFFF),
    surfaceMuted: Color(0xFFEFECE3),
    ink: Color(0xFF1F1F1F),
    inkMuted: Color(0xFF5E5C56),
    inkSubtle: Color(0xFF85837B),
    onInk: Color(0xFFF3EFE0),
    border: Color(0xFFE2DFD5),
    borderStrong: Color(0xFFBDB9AD),
    alertSubtle: Color(0xFFFBE4E6),
    accentOnInk: Color(0xFFB7A3F0),
    accentText: Color(0xFF613DC1),
    alertText: Color(0xFFC21F35),
  );

  final Color canvas;
  final Color surface;
  final Color surfaceMuted;
  final Color ink;
  final Color inkMuted;
  final Color inkSubtle;

  /// Text and icons on an [ink] background.
  final Color onInk;
  final Color border;
  final Color borderStrong;
  final Color alertSubtle;

  /// Accent text (e.g. the toast action) on an [ink] fill: the accent in
  /// dark mode (cream fill), a light purple in light mode (dark fill).
  final Color accentOnInk;

  /// Accent text and links on the canvas or a surface (the accent is too
  /// dark to read on the dark canvas).
  final Color accentText;

  /// Alert text and icons on the canvas or a surface.
  final Color alertText;

  @override
  TikumPalette copyWith({
    Color? canvas,
    Color? surface,
    Color? surfaceMuted,
    Color? ink,
    Color? inkMuted,
    Color? inkSubtle,
    Color? onInk,
    Color? border,
    Color? borderStrong,
    Color? alertSubtle,
    Color? accentOnInk,
    Color? accentText,
    Color? alertText,
  }) => TikumPalette(
    canvas: canvas ?? this.canvas,
    surface: surface ?? this.surface,
    surfaceMuted: surfaceMuted ?? this.surfaceMuted,
    ink: ink ?? this.ink,
    inkMuted: inkMuted ?? this.inkMuted,
    inkSubtle: inkSubtle ?? this.inkSubtle,
    onInk: onInk ?? this.onInk,
    border: border ?? this.border,
    borderStrong: borderStrong ?? this.borderStrong,
    alertSubtle: alertSubtle ?? this.alertSubtle,
    accentOnInk: accentOnInk ?? this.accentOnInk,
    accentText: accentText ?? this.accentText,
    alertText: alertText ?? this.alertText,
  );

  @override
  TikumPalette lerp(covariant TikumPalette? other, double t) {
    if (other == null) return this;
    return TikumPalette(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceMuted: Color.lerp(surfaceMuted, other.surfaceMuted, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      inkMuted: Color.lerp(inkMuted, other.inkMuted, t)!,
      inkSubtle: Color.lerp(inkSubtle, other.inkSubtle, t)!,
      onInk: Color.lerp(onInk, other.onInk, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      alertSubtle: Color.lerp(alertSubtle, other.alertSubtle, t)!,
      accentOnInk: Color.lerp(accentOnInk, other.accentOnInk, t)!,
      accentText: Color.lerp(accentText, other.accentText, t)!,
      alertText: Color.lerp(alertText, other.alertText, t)!,
    );
  }
}

extension TikumPaletteOf on BuildContext {
  /// The current mode's [TikumPalette] (from [tikumTheme]).
  TikumPalette get colors => Theme.of(this).extension<TikumPalette>()!;
}

/// Colours that are the same in dark and light mode: accent, alert,
/// success, the text on them, the scrim and the category colours. The neutral colours
/// live in [TikumPalette] (`context.colors`).
abstract final class TikumColors {
  /// Text and icons on an accent, alert, success or category fill.
  static const onColor = Color(0xFFF3EFE0);
  static const accent = Color(0xFF613DC1);
  static const alert = Color(0xFFD7263D);

  /// Switch on.
  static const success = Color(0xFF2F855A);
  static const scrim = Color(0x99000000); // black 60%

  /// Read ✓✓ on my (accent) chat bubbles: the Entertainment hue lightened,
  /// about 4.7:1 on the accent.
  static const readTick = Color(0xFFF0CF73);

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

/// Text styles without a colour: text takes it from the theme (the palette's
/// ink). Callers set others with copyWith(color: context.colors.inkMuted).
abstract final class TikumText {
  static const title24 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 24,
    fontWeight: FontWeight.w600,
  );
  static const title20 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 20,
    fontWeight: FontWeight.w600,
  );
  static const title18Bold = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 18,
    fontWeight: FontWeight.w700,
  );
  static const title18 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 18,
    fontWeight: FontWeight.w600,
  );
  static const title16Bold = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 16,
    fontWeight: FontWeight.w700,
  );
  static const title16 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 16,
    fontWeight: FontWeight.w600,
  );
  static const body15 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 15,
    fontWeight: FontWeight.w400,
  );
  static const body15Medium = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 15,
    fontWeight: FontWeight.w500,
  );
  static const body15SemiBold = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 15,
    fontWeight: FontWeight.w600,
  );
  static const body14 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 14,
    fontWeight: FontWeight.w400,
  );
  static const body14Medium = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 14,
    fontWeight: FontWeight.w500,
  );
  static const body14SemiBold = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 14,
    fontWeight: FontWeight.w600,
  );
  static const body13 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 13,
    fontWeight: FontWeight.w400,
  );
  static const body13Medium = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 13,
    fontWeight: FontWeight.w500,
  );
  static const body13SemiBold = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 13,
    fontWeight: FontWeight.w600,
  );
  static const body12 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 12,
    fontWeight: FontWeight.w400,
  );
  static const body12Medium = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 12,
    fontWeight: FontWeight.w500,
  );
  static const body12SemiBold = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 12,
    fontWeight: FontWeight.w600,
  );
  static const body11 = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 11,
    fontWeight: FontWeight.w400,
  );
  static const body11Bold = TextStyle(
    fontFamily: TikumFonts.sans,
    fontSize: 11,
    fontWeight: FontWeight.w700,
    height: 14 / 11,
  );
  static const tag12 = TextStyle(
    fontFamily: TikumFonts.condensed,
    fontSize: 12,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.72,
  );
  static const tag11 = TextStyle(
    fontFamily: TikumFonts.condensed,
    fontSize: 11,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.66,
  );
  static const mono12 = TextStyle(
    fontFamily: TikumFonts.mono,
    fontSize: 12,
    fontWeight: FontWeight.w400,
  );
  static const mono11 = TextStyle(
    fontFamily: TikumFonts.mono,
    fontSize: 11,
    fontWeight: FontWeight.w400,
  );
}

/// App theme for [brightness] (dark by default).
ThemeData tikumTheme([Brightness brightness = Brightness.dark]) {
  final isDark = brightness == Brightness.dark;
  final palette = isDark ? TikumPalette.dark : TikumPalette.light;
  final scheme = isDark
      ? ColorScheme.dark(
          primary: TikumColors.accent,
          onPrimary: TikumColors.onColor,
          secondary: TikumColors.accent,
          onSecondary: TikumColors.onColor,
          surface: palette.surface,
          onSurface: palette.ink,
          error: TikumColors.alert,
          onError: TikumColors.onColor,
        )
      : ColorScheme.light(
          primary: TikumColors.accent,
          onPrimary: TikumColors.onColor,
          secondary: TikumColors.accent,
          onSecondary: TikumColors.onColor,
          surface: palette.surface,
          onSurface: palette.ink,
          error: TikumColors.alert,
          onError: TikumColors.onColor,
        );
  final base = ThemeData(brightness: brightness, fontFamily: TikumFonts.sans);
  return ThemeData(
    brightness: brightness,
    fontFamily: TikumFonts.sans,
    scaffoldBackgroundColor: palette.canvas,
    colorScheme: scheme,
    textTheme: base.textTheme.apply(
      bodyColor: palette.ink,
      displayColor: palette.ink,
      fontFamily: TikumFonts.sans,
    ),
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: TikumColors.accent,
      selectionHandleColor: TikumColors.accent,
      selectionColor: Color(0x66613DC1),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: palette.canvas,
      foregroundColor: palette.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      systemOverlayStyle: isDark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
    ),
    dividerTheme: DividerThemeData(color: palette.border),
    extensions: [palette],
  );
}
