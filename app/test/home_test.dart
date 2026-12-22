import 'package:flutter_test/flutter_test.dart';

import 'test_app.dart';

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
}
