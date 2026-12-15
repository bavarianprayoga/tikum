import 'dart:io';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/features/auth/auth_widgets.dart';

void main() {
  testWidgets('the logo dots are lavender in dark mode, violet in light', (
    tester,
  ) async {
    // The accent preset doesn't recolour the brand.
    for (final (mode, dot) in [
      (Brightness.dark, TikumPalette.dark.accent),
      (Brightness.light, TikumPalette.light.accent),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: tikumTheme(mode, TikumAccent.teal),
          home: const TikumLogo(),
        ),
      );
      await tester.pumpAndSettle();
      final pictures = tester.widgetList<SvgPicture>(find.byType(SvgPicture));
      expect(pictures, hasLength(2));
      for (final picture in pictures) {
        final loader = picture.bytesLoader as SvgAssetLoader;
        final svg = File(loader.assetName).readAsStringSync();
        final drawn = RegExp('#([0-9A-F]{6})').allMatches(svg).single[1]!;
        expect(
          loader.colorMapper!.substitute(
            null,
            'path',
            'fill',
            Color(int.parse('FF$drawn', radix: 16)),
          ),
          dot,
          reason: '${loader.assetName} $mode',
        );
      }
    }
  });

  // Android draws these before Flutter runs, so they repeat the theme.
  test('the launch logo and the app icon use the theme\'s accents', () {
    String res(String path) =>
        File('android/app/src/main/res/$path').readAsStringSync();
    String hex(Color c) =>
        '#${c.toARGB32().toRadixString(16).substring(2).toUpperCase()}';

    for (final (values, palette) in [
      ('values', TikumPalette.light),
      ('values-night', TikumPalette.dark),
    ]) {
      final colors = res('$values/colors.xml');
      expect(colors, contains('"launch_dot">${hex(palette.accent)}<'));
      expect(colors, contains('"launch_ink">${hex(palette.ink)}<'));
      expect(colors, contains('"tikum_canvas">${hex(palette.canvas)}<'));
    }
    expect(
      res('drawable/ic_launcher_foreground.xml'),
      contains('"${hex(TikumPalette.dark.accent)}"'),
    );
  });
}
