import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/menu.dart';

/// A ⋯ button at [align] on a 400x600 page.
Future<List<String>> _pumpButton(WidgetTester tester, Alignment align) async {
  tester.view.physicalSize = const Size(400, 600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final log = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: tikumTheme(),
      home: Scaffold(
        body: Align(
          alignment: align,
          child: TikumMenuButton(
            icon: TikumIcons.more,
            label: 'more',
            actions: () => [
              TikumMenuItem(label: 'Share', value: () => log.add('share')),
              TikumMenuItem(label: 'Copy', value: () => log.add('copy')),
            ],
          ),
        ),
      ),
    ),
  );
  return log;
}

final _button = find.byType(TikumMenuButton);
final _menu = find.byType(TikumMenuPanel);

void main() {
  testWidgets('it opens under its button, on its side, and runs a row', (
    tester,
  ) async {
    final log = await _pumpButton(tester, Alignment.topRight);
    await tester.tap(_button);
    await tester.pumpAndSettle();
    final button = tester.getRect(_button);
    final menu = tester.getRect(_menu);
    expect(menu.top, button.bottom + 4);
    expect(menu.right, 390, reason: 'a margin of 10');

    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(log, ['copy']);
    expect(_menu, findsNothing);
  });

  testWidgets('without room below it opens above', (tester) async {
    await _pumpButton(tester, Alignment.bottomLeft);
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(_menu).bottom,
      lessThanOrEqualTo(tester.getRect(_button).top),
    );
    expect(tester.getRect(_menu).left, 10);
  });

  testWidgets('Back and a tap outside close it without running anything', (
    tester,
  ) async {
    final log = await _pumpButton(tester, Alignment.topRight);
    for (final close in [
      () => tester.tapAt(const Offset(20, 500)),
      () => tester.binding.handlePopRoute(),
    ]) {
      await tester.tap(_button);
      await tester.pumpAndSettle();
      await close();
      await tester.pumpAndSettle();
      expect(_menu, findsNothing);
    }
    expect(log, isEmpty);
  });

  testWidgets('a label too long for large text wraps instead of being cut', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    const label = 'Leave session';
    await tester.pumpWidget(
      MaterialApp(
        theme: tikumTheme(),
        home: Scaffold(
          body: TikumMenuButton(
            icon: TikumIcons.more,
            label: 'more',
            actions: () => [TikumMenuItem(value: () {}, label: label)],
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TikumMenuButton));
    await tester.pumpAndSettle();
    final text = tester.renderObject<RenderParagraph>(find.text(label));
    expect(text.didExceedMaxLines, isFalse);
    expect(
      tester
          .getRect(find.byType(TikumMenuRow))
          .contains(tester.getRect(find.text(label)).bottomLeft),
      isTrue,
    );
  });
}
