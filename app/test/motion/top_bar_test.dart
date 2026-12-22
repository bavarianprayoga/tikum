import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/bars.dart';

void main() {
  testWidgets('Past pill is tappable across its 48 px box', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: tikumTheme(),
        home: Scaffold(
          appBar: TikumTopBar(title: 'Sessions', onPast: () => taps++),
        ),
      ),
    );
    final pill = tester.getRect(
      find
          .ancestor(of: find.text('Past'), matching: find.byType(DecoratedBox))
          .first,
    );
    final inkWell = tester.getRect(
      find.ancestor(of: find.text('Past'), matching: find.byType(InkWell)),
    );
    expect(inkWell.height, 48);

    // Just above the pill's visual edge, still inside the 48 px box.
    await tester.tapAt(Offset(pill.center.dx, inkWell.top + 2));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });
}
