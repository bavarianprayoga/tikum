import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/widgets/card_grid.dart';
import 'package:tikum/core/widgets/rows.dart';
import 'package:tikum/core/widgets/ticket.dart';

import 'test_app.dart';

/// A grid of [count] boxes in a [width] wide area; returns their rects.
Future<List<Rect>> _pumpGrid(
  WidgetTester tester,
  double width, {
  int count = 4,
  bool fillRow = false,
  double textScale = 1,
}) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: TikumCardGrid(
              fillRow: fillRow,
              children: [
                for (var i = 0; i < count; i++)
                  SizedBox(key: ValueKey(i), height: 50),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  return [
    for (var i = 0; i < count; i++) tester.getRect(find.byKey(ValueKey(i))),
  ];
}

int _columns(List<Rect> rects) =>
    rects.where((r) => r.top == rects.first.top).length;

/// Resizes the running app to [size] in dp, as unfolding or rotating does.
Future<void> _resize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('columns follow the width: phone 1, tablet 2, landscape 3', (
    tester,
  ) async {
    // The screen width less the 16 px margins.
    for (final (screen, columns) in [
      (360.0, 1),
      (412.0, 1),
      (600.0, 2),
      (673.0, 2),
      (720.0, 2),
      (1152.0, 3),
    ]) {
      final rects = await _pumpGrid(tester, screen - 32);
      expect(_columns(rects), columns, reason: '$screen dp');
      // The columns share the whole width.
      expect(rects.first.left, 0);
      expect(
        rects[columns - 1].right,
        moreOrLessEquals(screen - 32),
        reason: '$screen dp',
      );
    }
  });

  testWidgets('larger text takes wider columns', (tester) async {
    expect(_columns(await _pumpGrid(tester, 688)), 2);
    expect(_columns(await _pumpGrid(tester, 688, textScale: 1.3)), 1);
  });

  testWidgets('fillRow: one child alone keeps the full width', (tester) async {
    final filled = await _pumpGrid(tester, 688, count: 1, fillRow: true);
    expect(filled.single.width, 688);
    final card = await _pumpGrid(tester, 688, count: 1);
    expect(card.single.width, 338);
  });

  testWidgets('a category lists its sessions side by side on a tablet, and '
      'in one column once folded', (tester) async {
    await pumpTikumApp(tester);
    await _resize(tester, const Size(720, 1152));
    GoRouter.of(tester.element(find.byType(Scaffold).first))
        .go('/discover/category/sports');
    await tester.pumpAndSettle();

    Rect card(int i) => tester.getRect(find.byType(TikumSessionCard).at(i));
    expect(card(1).top, card(0).top);
    expect(card(1).left, greaterThan(card(0).right));

    await _resize(tester, const Size(412, 917));
    expect(card(0).width, 380);
    expect(card(1).top, greaterThan(card(0).bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Discover shows the category tiles side by side on a tablet', (
    tester,
  ) async {
    await pumpTikumApp(tester);
    await _resize(tester, const Size(720, 1152));
    GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/discover');
    await tester.pumpAndSettle();

    Rect tile(int i) => tester.getRect(find.byType(TikumCategoryTile).at(i));
    expect(tile(1).top, tile(0).top);
    expect(tile(2).top, greaterThan(tile(0).bottom));
    expect(tester.takeException(), isNull);
  });
}
