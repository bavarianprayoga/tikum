import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme.dart';

/// One value per SVG in app/assets/images/empty/: the illustrations of the
/// empty screens, drawn in the dark palette with the violet accent.
enum TikumIllustration {
  sessions,
  chats,
  notifications,
  friends,
  search;

  String get asset => 'assets/images/empty/$name.svg';
}

/// Swaps the dark palette's colours an illustration is drawn in for the same
/// roles of [palette], so it follows the mode and the accent.
// ponytail: the 200 ms theme animation parses the SVG again for every colour
// in between; pass the final palette if a theme change ever stutters.
class IllustrationColors extends ColorMapper {
  const IllustrationColors(this.palette);

  final TikumPalette palette;

  /// The colours an illustration may use, with the role each one stands for.
  static final Map<Color, Color Function(TikumPalette)> roles = {
    TikumPalette.dark.ink: (p) => p.ink,
    TikumPalette.dark.inkMuted: (p) => p.inkMuted,
    TikumPalette.dark.inkSubtle: (p) => p.inkSubtle,
    TikumPalette.dark.surface: (p) => p.surface,
    TikumPalette.dark.surfaceMuted: (p) => p.surfaceMuted,
    TikumPalette.dark.border: (p) => p.border,
    TikumPalette.dark.borderStrong: (p) => p.borderStrong,
    TikumPalette.dark.accent: (p) => p.accent,
  };

  @override
  Color substitute(
    String? id,
    String elementName,
    String attributeName,
    Color color,
  ) => roles[color]?.call(palette) ?? color;

  // By value: flutter_svg caches a parsed picture by its mapper.
  @override
  bool operator ==(Object other) =>
      other is IllustrationColors && other.palette == palette;

  @override
  int get hashCode => palette.hashCode;
}
