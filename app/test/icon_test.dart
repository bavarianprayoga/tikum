import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_svg/flutter_svg.dart' show svg;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/core/widgets/icon.dart';

import 'test_app.dart';

/// What flutter_svg paints for a 24 px [icon]: the share that is solid, the
/// share that is a tint, and the alpha at a point of the 24 x 24 grid.
Future<({double solid, double tint, int Function(double, double) at})> _painted(
  WidgetTester tester,
  TikumIcons icon,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: tikumTheme(),
      home: Center(
        child: RepaintBoundary(
          key: ValueKey(icon),
          child: TikumIcon(icon, color: const Color(0xFFFFFFFF)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(ValueKey(icon)),
  );
  final bytes = (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 4);
    return image.toByteData(format: ui.ImageByteFormat.rawRgba);
  }))!;
  var solid = 0, tint = 0;
  for (var i = 3; i < bytes.lengthInBytes; i += 4) {
    final alpha = bytes.getUint8(i);
    if (alpha > 230) solid++;
    // .24 of 255, with no edge pixels.
    if (alpha > 55 && alpha < 68) tint++;
  }
  final total = bytes.lengthInBytes / 4;
  return (
    solid: solid / total,
    tint: tint / total,
    at: (x, y) =>
        bytes.getUint8(((y * 4).round() * 96 + (x * 4).round()) * 4 + 3),
  );
}

void main() {
  test('every icon has a file and every file an icon', () {
    final files = {
      for (final file in Directory('assets/icons').listSync())
        file.uri.pathSegments.last,
    };
    expect(files, {for (final icon in TikumIcons.values) '${icon.asset}.svg'});
  });

  // One ink, tinted by the widget: a fixed colour would break light mode,
  // and an opacity on the strokes would dim the icon.
  test('icons carry no colour of their own', () {
    for (final icon in TikumIcons.values) {
      final source = File('assets/icons/${icon.asset}.svg').readAsStringSync();
      // Black and white only say what a mask hides and shows.
      final drawn = source.replaceAll(RegExp(r'<mask[\s\S]*?</mask>'), '');
      expect(
        RegExp('"#').hasMatch(drawn),
        isFalse,
        reason: '${icon.name} has a colour',
      );
      expect(
        RegExp(r'[\s"](stroke-)?opacity=').hasMatch(drawn),
        isFalse,
        reason: '${icon.name} is dimmed',
      );
    }
  });

  testWidgets('every icon draws', (tester) async {
    // An earlier test's cached loads never finish inside this test's clock.
    rootBundle.clear();
    svg.cache.clear();
    for (final icon in TikumIcons.values) {
      final painted = await _painted(tester, icon);
      expect(painted.solid, greaterThan(0.01), reason: icon.name);
      expect(painted.solid, lessThan(0.75), reason: '${icon.name} is a blob');
    }
  });

  testWidgets('soft icons are tinted, the open tab icons filled', (
    tester,
  ) async {
    rootBundle.clear();
    svg.cache.clear();
    for (final (soft, solid) in [
      (TikumIcons.home, TikumIcons.homeSolid),
      (TikumIcons.discover, TikumIcons.discoverSolid),
      (TikumIcons.inbox, TikumIcons.inboxSolid),
      (TikumIcons.sessions, TikumIcons.sessionsSolid),
    ]) {
      final outline = await _painted(tester, soft);
      final filled = await _painted(tester, solid);
      expect(outline.tint, greaterThan(0.05), reason: soft.name);
      expect(filled.tint, lessThan(0.01), reason: solid.name);
      expect(filled.solid, greaterThan(outline.solid), reason: solid.name);
    }
  });

  // Cut out with an SVG mask: without it these are blobs.
  testWidgets('the cut-outs are open', (tester) async {
    rootBundle.clear();
    svg.cache.clear();
    for (final (icon, x, y, part) in [
      (TikumIcons.homeSolid, 12.0, 19.0, 'door'),
      (TikumIcons.discoverSolid, 12.0, 12.0, 'needle'),
      (TikumIcons.sessionsSolid, 11.1, 14.3, 'check'),
      (TikumIcons.bellOff, 13.4, 10.6, 'gap beside the slash'),
      (TikumIcons.eyeOff, 13.4, 10.6, 'gap beside the slash'),
    ]) {
      final painted = await _painted(tester, icon);
      expect(painted.at(x, y), lessThan(20), reason: '${icon.name}: $part');
    }
  });

  testWidgets('only the open tab shows its solid icon', (tester) async {
    const tabs = [
      ('Home', TikumIcons.home, TikumIcons.homeSolid),
      ('Discover', TikumIcons.discover, TikumIcons.discoverSolid),
      ('Social', TikumIcons.inbox, TikumIcons.inboxSolid),
      ('Sessions', TikumIcons.sessions, TikumIcons.sessionsSolid),
    ];
    await pumpTikumApp(tester);
    Finder tab(String label) => find.descendant(
      of: find.byType(TikumTabBar),
      matching: find.widgetWithText(InkWell, label),
    );
    for (final (open, _, _) in tabs) {
      await tester.tap(tab(open));
      await tester.pumpAndSettle();
      for (final (label, soft, solid) in tabs) {
        final icon = tester.widget<TikumIcon>(
          find.descendant(of: tab(label), matching: find.byType(TikumIcon)),
        );
        expect(
          icon.icon,
          label == open ? solid : soft,
          reason: '$label with $open open',
        );
      }
    }
  });

  // Android tints a notification's small icon and uses only its alpha, so
  // without one of its own a push shows the app icon's tile as a blank
  // square.
  test('a push has a one-colour icon', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(
      manifest,
      matches(
        RegExp(
          r'com\.google\.firebase\.messaging\.default_notification_icon"\s+'
          'android:resource="@drawable/ic_notification"',
        ),
      ),
    );
    final icon = File('android/app/src/main/res/drawable/ic_notification.xml')
        .readAsStringSync();
    final fills = RegExp('android:fillColor="([^"]+)"')
        .allMatches(icon)
        .map((m) => m[1])
        .toSet();
    expect(fills, {'#FFFFFF'});
  });
}
