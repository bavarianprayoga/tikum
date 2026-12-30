import 'dart:math' show max;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'page_transitions.dart' show TikumSideInsets;

/// Spacing between elements, in logical pixels.
abstract final class TikumSpace {
  /// A label and its supporting text.
  static const xs = 4.0;

  /// Closely related content within a group.
  static const sm = 8.0;

  /// Horizontal spacing between cards.
  static const md = 12.0;

  /// Groups of controls or fields in a form.
  static const lg = 16.0;

  /// Sections on a page.
  static const xl = 24.0;

  /// Major groups of content.
  static const xxl = 32.0;

  /// An empty state and the header above it.
  static const xxxl = 48.0;

  /// The side margin shared by pages, sheets and bars.
  static const page = lg;
}

/// Shared padding for page bodies and bottom controls.
abstract final class TikumInsets {
  /// Space around a section heading, including its optional subtitle.
  static const sectionHeader = EdgeInsets.only(
    top: TikumSpace.xl,
    bottom: TikumSpace.sm,
  );

  /// A scrolling page body.
  static const page = EdgeInsets.fromLTRB(
    TikumSpace.page,
    TikumSpace.sm,
    TikumSpace.page,
    TikumSpace.xl,
  );

  /// A scrolling body above a bar that supplies its own bottom gutter.
  static const pageAboveBar = EdgeInsets.fromLTRB(
    TikumSpace.page,
    TikumSpace.sm,
    TikumSpace.page,
    TikumSpace.lg,
  );

  /// Page margins without vertical padding.
  static const horizontal = EdgeInsets.symmetric(horizontal: TikumSpace.page);

  /// Space below the last control, including the system navigation area.
  static double bottomGutter(BuildContext context) =>
      bottomGutterFor(MediaQuery.paddingOf(context).bottom);

  /// For controls that read the unmodified view inset during keyboard motion.
  static double bottomGutterFor(double inset) =>
      max(inset + TikumSpace.lg, TikumSpace.xl);
}

/// Around a toast, 16 above the bottom of the page or the tab bar.
const tikumToastMargin = EdgeInsets.fromLTRB(
  TikumSpace.xl,
  0,
  TikumSpace.xl,
  TikumSpace.lg,
);

/// The colours that change between dark and light mode: the neutrals and
/// the accent. Read them with [TikumPaletteOf.colors] (`context.colors.ink`).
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
    required this.accent,
    required this.onAccent,
    required this.accentOnInk,
    required this.readTickOnAccent,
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
    accent: Color(0xFFB7A3F0),
    onAccent: Color(0xFF1F1F1F),
    accentOnInk: Color(0xFF613DC1),
    readTickOnAccent: Color(0xFF613DC1),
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
    accent: Color(0xFF613DC1),
    onAccent: Color(0xFFF3EFE0),
    accentOnInk: Color(0xFFB7A3F0),
    readTickOnAccent: Color(0xFFF0CF73),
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

  /// Fills (Create, the active segment, unread badges) and thin marks
  /// (spinners, the cursor, selected borders): lavender in dark mode, where
  /// the violet sinks into the canvas (2.9:1), violet in light mode.
  final Color accent;

  /// Text and icons on an [accent] fill.
  final Color onAccent;

  /// Accent on an [ink] fill (the toast action, the banner icon): violet in
  /// dark mode (cream fill), lavender in light mode (dark fill).
  final Color accentOnInk;

  /// Read ✓✓ on my (accent) chat bubble: the preset's deep tone on the
  /// light dark-mode accent (about 3.1:1), yellow on the deep light-mode
  /// accent (about 4.6:1).
  final Color readTickOnAccent;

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
    Color? accent,
    Color? onAccent,
    Color? accentOnInk,
    Color? readTickOnAccent,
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
    accent: accent ?? this.accent,
    onAccent: onAccent ?? this.onAccent,
    accentOnInk: accentOnInk ?? this.accentOnInk,
    readTickOnAccent: readTickOnAccent ?? this.readTickOnAccent,
    alertText: alertText ?? this.alertText,
  );

  // By value: tikumTheme builds a new palette on every call, and ThemeData
  // compares its extensions, so an equal theme mustn't animate a change.
  @override
  bool operator ==(Object other) =>
      other is TikumPalette &&
      other.canvas == canvas &&
      other.surface == surface &&
      other.surfaceMuted == surfaceMuted &&
      other.ink == ink &&
      other.inkMuted == inkMuted &&
      other.inkSubtle == inkSubtle &&
      other.onInk == onInk &&
      other.border == border &&
      other.borderStrong == borderStrong &&
      other.alertSubtle == alertSubtle &&
      other.accent == accent &&
      other.onAccent == onAccent &&
      other.accentOnInk == accentOnInk &&
      other.readTickOnAccent == readTickOnAccent &&
      other.alertText == alertText;

  @override
  int get hashCode => Object.hash(
    canvas,
    surface,
    surfaceMuted,
    ink,
    inkMuted,
    inkSubtle,
    onInk,
    border,
    borderStrong,
    alertSubtle,
    accent,
    onAccent,
    accentOnInk,
    readTickOnAccent,
    alertText,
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
      accent: Color.lerp(accent, other.accent, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      accentOnInk: Color.lerp(accentOnInk, other.accentOnInk, t)!,
      readTickOnAccent: Color.lerp(
        readTickOnAccent,
        other.readTickOnAccent,
        t,
      )!,
      alertText: Color.lerp(alertText, other.alertText, t)!,
    );
  }
}

extension TikumPaletteOf on BuildContext {
  /// The current mode's [TikumPalette] (from [tikumTheme]).
  TikumPalette get colors => Theme.of(this).extension<TikumPalette>()!;
}

/// Colours that are the same in dark and light mode: alert, success, the
/// text on them, the scrim, violet and the category colours. The neutrals
/// and the accent live in [TikumPalette] (`context.colors`).
abstract final class TikumColors {
  /// Text and icons on an alert, success, violet or category fill.
  static const onColor = Color(0xFFF3EFE0);

  /// Avatars, the map pin and the ongoing-photo tint: under [onColor] or on
  /// the light map in both modes, so it doesn't follow the accent.
  static const violet = Color(0xFF613DC1);

  /// [onColor] reads on it at tag size (4.5:1 or more).
  static const alert = Color(0xFFD0253B);

  /// Switch on.
  static const success = Color(0xFF2F855A);

  /// The tag of a session people can still join: [success], darkened so
  /// [onColor] reads on it at tag size (4.5:1 or more).
  static const open = Color(0xFF27734C);
  static const scrim = Color(0x99000000); // black 60%

  /// Read ✓✓ over media (on the black meta pill): the Entertainment hue
  /// lightened. On my accent bubble see [TikumPalette.readTickOnAccent].
  static const readTick = Color(0xFFF0CF73);

  // Deep enough for onColor text (about 4.9:1) on tags, stubs and avatars.
  static const _sports = Color(0xFF3E715B);
  static const _games = Color(0xFF83549B);
  static const _automotive = Color(0xFFBA373C);
  static const _foodDrinks = Color(0xFF2969A9);
  static const _entertainment = Color(0xFF8C5D01);
  static const _creativeLearning = Color(0xFFA24775);
  static const _others = Color(0xFF6A6760);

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

/// The accent presets (Settings > Accent colour), kept on the device.
/// [deep] is the light-mode accent and the dark-mode accentOnInk; [light]
/// the dark-mode accent and the light-mode accentOnInk. Violet is the
/// default ([TikumPalette.dark] and [TikumPalette.light]).
enum TikumAccent {
  violet('Violet', Color(0xFF613DC1), Color(0xFFB7A3F0)),
  blue('Blue', Color(0xFF045AB0), Color(0xFF84B2EE)),
  teal('Teal', Color(0xFF09675E), Color(0xFF56C0B4)),
  orange('Orange', Color(0xFF944403), Color(0xFFEB9D71)),
  pink('Pink', Color(0xFFA3296F), Color(0xFFE499BC));

  const TikumAccent(this.label, this.deep, this.light);

  final String label;
  final Color deep;
  final Color light;
}

/// Page transitions over [canvas]: Fade Forwards (a push or pop without
/// the back gesture) paints its colour behind the page it covers, and the
/// default surface flashed white (lighter grey in dark mode) between two
/// pages. [inShell] swaps predictive back for plain Fade Forwards (the
/// app shell, router.dart). Made once per canvas: a new builder makes the
/// theme unequal to the last one, so MaterialApp would animate to the
/// same theme on every rebuild.
PageTransitionsTheme tikumPageTransitions(
  Color canvas, {
  bool inShell = false,
}) => _pageTransitions.putIfAbsent(
  (canvas, inShell),
  () => PageTransitionsTheme(
    builders: {
      for (final MapEntry(:key, :value) in {
        ...const PageTransitionsTheme().builders,
        TargetPlatform.android: inShell
            ? FadeForwardsPageTransitionsBuilder(backgroundColor: canvas)
            : PredictiveBackPageTransitionsBuilder(fallbackColor: canvas),
      }.entries)
        key: _InsetPageTransitions(value),
    },
  ),
);

/// [_motion] around a page kept clear of the sides ([TikumSideInsets]).
class _InsetPageTransitions extends PageTransitionsBuilder {
  const _InsetPageTransitions(this._motion);

  final PageTransitionsBuilder _motion;

  @override
  Duration get transitionDuration => _motion.transitionDuration;

  @override
  Duration get reverseTransitionDuration => _motion.reverseTransitionDuration;

  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      _motion.delegatedTransition;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => _motion.buildTransitions(
    route,
    context,
    animation,
    secondaryAnimation,
    TikumSideInsets(child: child),
  );
}

final _pageTransitions = <(Color, bool), PageTransitionsTheme>{};

/// App theme for [brightness] (dark by default) in the [accent] preset
/// (violet by default).
ThemeData tikumTheme([
  Brightness brightness = Brightness.dark,
  TikumAccent accent = TikumAccent.violet,
]) {
  final isDark = brightness == Brightness.dark;
  final palette = isDark
      ? TikumPalette.dark.copyWith(
          accent: accent.light,
          accentOnInk: accent.deep,
          readTickOnAccent: accent.deep,
        )
      : TikumPalette.light.copyWith(
          accent: accent.deep,
          accentOnInk: accent.light,
        );
  final scheme = isDark
      ? ColorScheme.dark(
          primary: palette.accent,
          onPrimary: palette.onAccent,
          secondary: palette.accent,
          onSecondary: palette.onAccent,
          surface: palette.surface,
          onSurface: palette.ink,
          error: TikumColors.alert,
          onError: TikumColors.onColor,
        )
      : ColorScheme.light(
          primary: palette.accent,
          onPrimary: palette.onAccent,
          secondary: palette.accent,
          onSecondary: palette.onAccent,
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
    pageTransitionsTheme: tikumPageTransitions(palette.canvas),
    textTheme: base.textTheme.apply(
      bodyColor: palette.ink,
      displayColor: palette.ink,
      fontFamily: TikumFonts.sans,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: palette.accent,
      selectionHandleColor: palette.accent,
      selectionColor: palette.accent.withValues(alpha: 0.4),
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
    snackBarTheme: const SnackBarThemeData(insetPadding: tikumToastMargin),
    extensions: [palette],
  );
}
