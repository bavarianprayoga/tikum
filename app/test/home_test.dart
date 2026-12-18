import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/widgets/ticket.dart';

import 'test_app.dart';

Finder _stub(String slug) => find.byKey(ValueKey('category-stub-$slug'));

void main() {
  testWidgets('Home leads with my next tickets and the categories', (
    tester,
  ) async {
    await pumpTikumApp(tester);

    expect(find.text('Your tickets'), findsOneWidget);
    expect(find.text('No tickets yet'), findsNothing);
    // Board Game Night is Happening now, so it isn't a ticket as well.
    expect(find.text('Board Game Night'), findsOneWidget);
    expect(find.text('Browse by category'), findsOneWidget);
  });

  testWidgets('Home leaves 24 px between sections and 8 px between rows', (
    tester,
  ) async {
    await pumpTikumApp(tester);

    final rows = find.byType(TikumSessionListRow);
    final first = tester.getRect(rows.at(0));
    final second = tester.getRect(rows.at(1));
    expect(second.top - first.bottom, 8);
    expect(first.top - tester.getRect(find.text('Your tickets')).bottom, 8);
    expect(
      tester.getRect(find.text('Browse by category')).top - second.bottom,
      24,
    );
    expect(
      tester.getRect(_stub('games')).left -
          tester.getRect(_stub('sports')).right,
      12,
    );
  });

  for (final width in [360.0, 412.0, 800.0]) {
    testWidgets('two category stubs are as wide as a card at $width px', (
      tester,
    ) async {
      await pumpTikumApp(tester);
      tester.view.physicalSize = Size(width * 3, 2751);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.widgetWithText(TikumSessionCard, 'Basketball 3x3'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final card = tester.getRect(find.byType(TikumSessionCard).first);
      final sports = tester.getRect(_stub('sports'));
      final games = tester.getRect(_stub('games'));
      expect(card.width, inInclusiveRange(208, 260));
      expect(sports.left, card.left);
      expect(games.right, card.right);
    });
  }

  testWidgets('category stubs are all as tall, long names too', (tester) async {
    await pumpTikumApp(tester);
    final height = tester.getSize(_stub('sports')).height;
    expect(tester.getSize(_stub('creative_learning')).height, height);
  });
}
