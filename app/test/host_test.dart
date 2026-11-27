import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/rows.dart';
import 'package:tikum/features/participants/manage_participants_screen.dart';
import 'package:tikum/features/sessions/host_session_view.dart';
import 'package:tikum/features/sessions/session_detail_screen.dart';

/// Fixtures are read synchronously from disk (flutter test runs in the
/// package root), so loading completes inside the fake-async test zone.
TikumApi _testApi() => TikumApi(
  backend: SampleBackend(
    loadAsset: (key) async => File(key).readAsStringSync(),
  ),
);

Future<void> _pump(WidgetTester tester, Widget home) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiProvider.overrideWithValue(_testApi())],
      child: MaterialApp(theme: tikumTheme(), home: home),
    ),
  );
  await tester.pumpAndSettle();
}

/// Opens the reschedule sheet for [sessionId] with a given start time.
class _RescheduleHarness extends ConsumerWidget {
  const _RescheduleHarness({required this.sessionId, required this.start});

  final String sessionId;
  final DateTime start;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider(sessionId)).value;
    return Scaffold(
      body: Center(
        child: session == null
            ? const SizedBox.shrink()
            : TextButton(
                onPressed: () =>
                    showRescheduleSheet(context, session, initialStart: start),
                child: const Text('Open reschedule'),
              ),
      ),
    );
  }
}

void main() {
  testWidgets('s19: host view links to participants with 2 requests', (
    tester,
  ) async {
    await _pump(tester, const SessionDetailScreen(sessionId: 's19'));

    expect(find.text('Your session'), findsOneWidget);
    expect(find.text('Manage participants'), findsOneWidget);
    expect(find.textContaining('2 requests waiting'), findsOneWidget);
    expect(find.text('Edit'), findsOneWidget);
  });

  testWidgets('s19: approving Andre moves him under Joined', (tester) async {
    await _pump(tester, const ManageParticipantsScreen(sessionId: 's19'));

    expect(find.text('Requests · 2'), findsOneWidget);
    expect(find.text('Joined · 4 of 6'), findsOneWidget);

    final andreRequest = find.ancestor(
      of: find.text('Andre Putra'),
      matching: find.byType(TikumUserRow),
    );
    final approve = find.descendant(
      of: andreRequest,
      matching: find.byWidgetPredicate(
        (w) => w is TikumIcon && w.icon == TikumIcons.check,
      ),
    );
    expect(approve, findsOneWidget);
    await tester.tap(approve);
    await tester.pumpAndSettle();

    expect(find.text('Requests · 1'), findsOneWidget);
    expect(find.text('Joined · 5 of 6'), findsOneWidget);
    expect(find.text('Andre Putra'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Andre Putra')).dy,
      greaterThan(tester.getTopLeft(find.text('Joined · 5 of 6')).dy),
    );
  });

  testWidgets('s17: under-minimum notice opens the reschedule sheet', (
    tester,
  ) async {
    await _pump(tester, const SessionDetailScreen(sessionId: 's17'));

    expect(find.text('Under minimum: 2 of 4 joined'), findsOneWidget);
    await tester.tap(find.text('Reschedule'));
    await tester.pumpAndSettle();

    expect(find.text('Reschedule Car Meetup'), findsOneWidget);
    expect(find.text('Reschedule & invite 1'), findsOneWidget);
    expect(find.text(pastTimeMessage), findsNothing);
  });

  testWidgets('s17: a past start time shows the error and blocks the button', (
    tester,
  ) async {
    await _pump(
      tester,
      _RescheduleHarness(
        sessionId: 's17',
        // Fri 14 Nov 12:00 in Jakarta, before the sample "now" (19:30).
        start: DateTime.utc(2025, 11, 14, 5),
      ),
    );
    await tester.tap(find.text('Open reschedule'));
    await tester.pumpAndSettle();

    expect(find.text('Reschedule Car Meetup'), findsOneWidget);
    expect(
      find.text('This time has already passed. Pick a time after now.'),
      findsOneWidget,
    );
    final button = tester.widget<TikumButton>(
      find.widgetWithText(TikumButton, 'Reschedule & invite 1'),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('s17: cancelling with an empty reason is blocked', (
    tester,
  ) async {
    await _pump(tester, const SessionDetailScreen(sessionId: 's17'));

    await tester.tap(find.text('Cancel session'));
    await tester.pumpAndSettle();
    expect(find.text('Cancel Car Meetup?'), findsOneWidget);

    final dialog = find.byType(TikumDialog);
    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(TextField)),
      '',
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: dialog, matching: find.text('Cancel session')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Add a reason for the participants.'), findsOneWidget);
    expect(find.text('Cancel Car Meetup?'), findsOneWidget);
    expect(find.text('Session cancelled'), findsNothing);
    // The session is still under minimum (not cancelled).
    expect(find.text('Under minimum: 2 of 4 joined'), findsOneWidget);
  });
}
