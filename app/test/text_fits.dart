import 'dart:io';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The app's own fonts: the test font is much wider than they are.
Future<void> loadAppFonts() async {
  const fonts = {
    'Plus Jakarta Sans': 'PlusJakartaSans',
    'Barlow Condensed': 'BarlowCondensed',
    'Roboto Mono': 'RobotoMono',
  };
  final files = Directory('assets/fonts').listSync().whereType<File>();
  for (final MapEntry(key: family, value: name) in fonts.entries) {
    final loader = FontLoader(family);
    for (final file in files.where((f) => f.path.contains('$name-'))) {
      loader.addFont(file.readAsBytes().then((b) => b.buffer.asByteData()));
    }
    await loader.load();
  }
}

/// A 360 x 780 px phone.
void smallPhone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

/// Texts laid out shorter than their lines need: cut off at the bottom.
List<String> _cutOff(WidgetTester tester) => [
  for (final p in tester.allRenderObjects.whereType<RenderParagraph>())
    if (p.hasSize &&
        p.size.width > 0 &&
        p.getMinIntrinsicHeight(p.size.width) > p.size.height + 0.5)
      p.text.toPlainText(),
];

/// Nothing overflowed (a RenderFlex overflow is reported as an exception)
/// and no text is cut off.
void expectFits(WidgetTester tester) {
  expect(tester.takeException(), isNull);
  expect(_cutOff(tester), isEmpty);
}
