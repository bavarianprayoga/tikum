import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/core/widgets/labels.dart';

/// The coloured box behind [count].
Size _pillSize(WidgetTester tester, String count) => tester.getSize(
  find
      .ancestor(of: find.text(count), matching: find.byType(DecoratedBox))
      .first,
);

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    theme: tikumTheme(),
    home: Scaffold(
      body: Center(child: SizedBox(width: 380, child: child)),
    ),
  ),
);

void main() {
  testWidgets('a segment badge is a circle, not as tall as the segment', (
    tester,
  ) async {
    await _pump(
      tester,
      TikumSegmentedControl(
        segments: const ['Sessions', 'Friends', 'System'],
        selectedIndex: 0,
        onChanged: (_) {},
        badges: const [null, 1, 12],
      ),
    );
    await tester.pumpAndSettle();

    // The segment is 38 tall; the badge used to stretch to it. (The test
    // font draws every glyph 1 em wide, so only the height is like the
    // phone's, where one digit fits the 18 minimum width.)
    final one = _pillSize(tester, '1');
    expect(one.height, 18);
    expect(one.width, greaterThanOrEqualTo(18));
    expect(_pillSize(tester, '12').height, 18);
  });

  testWidgets('a count badge is 18 tall with an 18 minimum width', (
    tester,
  ) async {
    await _pump(tester, const Row(children: [TikumBadge(3)]));
    await tester.pumpAndSettle();

    final size = _pillSize(tester, '3');
    expect(size.height, 18);
    expect(size.width, greaterThanOrEqualTo(18));
  });

  testWidgets('a count past 99 shows as 99+', (tester) async {
    await _pump(tester, const Row(children: [TikumBadge(100)]));
    await tester.pumpAndSettle();

    expect(find.text('99+'), findsOneWidget);
    expect(find.text('100'), findsNothing);
  });
}
