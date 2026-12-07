import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/features/users/report_sheet.dart';

import 'test_app.dart';

/// Opens Raka's profile and the report sheet.
Future<void> _openReport(WidgetTester tester) async {
  await pumpTikumApp(tester);
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/user/u-raka');
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Report Raka'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Report Raka'));
  await tester.pumpAndSettle();
}

void main() {
  // The sample backend checks `reason` against social.md's codes, as the
  // API does.
  for (final label in [
    'Asked for more than the listed fee',
    "Didn't show up or cancelled last minute",
    'Something else',
  ]) {
    testWidgets('reporting a person for "$label" sends a reason code', (
      tester,
    ) async {
      await _openReport(tester);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Submit report'));
      await tester.pumpAndSettle();

      expect(find.text(reportSentMessage), findsOneWidget);
    });
  }
}
