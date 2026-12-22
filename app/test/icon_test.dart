import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_svg/flutter_svg.dart' show svg;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/icon.dart';

/// The share of a 24 px [icon] that flutter_svg paints solid.
Future<double> _painted(WidgetTester tester, TikumIcons icon) async {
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
  var solid = 0;
  for (var i = 3; i < bytes.lengthInBytes; i += 4) {
    final alpha = bytes.getUint8(i);
    if (alpha > 230) solid++;
  }
  return solid / (bytes.lengthInBytes / 4);
}

void main() {
  testWidgets('every icon draws', (tester) async {
    // An earlier test's cached loads never finish inside this test's clock.
    rootBundle.clear();
    svg.cache.clear();
    for (final icon in TikumIcons.values) {
      final solid = await _painted(tester, icon);
      expect(solid, greaterThan(0.01), reason: icon.name);
      expect(solid, lessThan(0.75), reason: '${icon.name} is a blob');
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
