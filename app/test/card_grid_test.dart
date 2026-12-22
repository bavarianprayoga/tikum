import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/widgets/card_grid.dart';

/// A grid of four boxes in a [width] wide area; returns their rects.
Future<List<Rect>> _pumpGrid(
  WidgetTester tester,
  double width, {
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
              children: [
                for (var i = 0; i < 4; i++)
                  SizedBox(key: ValueKey(i), height: 50),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  return [for (var i = 0; i < 4; i++) tester.getRect(find.byKey(ValueKey(i)))];
}

int _columns(List<Rect> rects) =>
    rects.where((r) => r.top == rects.first.top).length;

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
}
