import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/widgets/feedback.dart';

/// Reopen the same sheet after a swipe and dismiss it via the exposed scrim.
Future<void> checkSheetDismissal(
  WidgetTester tester,
  Future<void> Function() open,
) async {
  final handle = find.byType(TikumSheetHandle);
  for (final drag in [true, false]) {
    await open();
    await tester.pumpAndSettle();
    expect(handle, findsOneWidget);
    final top = tester.getTopLeft(handle).dy;
    if (drag) {
      await tester.fling(handle, const Offset(0, 500), 1800);
    } else {
      expect(top, greaterThan(32));
      await tester.tapAt(Offset(100, top - 32));
    }
    await tester.pumpAndSettle();
    expect(handle, findsNothing, reason: drag ? 'drag down' : 'tap outside');
  }
}
