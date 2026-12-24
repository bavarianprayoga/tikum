import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/clock.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/features/sessions/create_widgets.dart';
import 'package:tikum/main.dart';

import 'test_app.dart';

/// Answers from the sample backend and records the POST /sessions bodies.
/// With [sourceStart], GET /sessions/s1 answers with s1 moved to that start,
/// 2 hours long, with its deadline 3 hours before.
class _Transport implements ApiTransport {
  _Transport(this._backend, {this.sourceStart});

  final SampleBackend _backend;
  final DateTime? sourceStart;
  final posts = <Map<String, Object?>>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'POST' && path == '/sessions') {
      posts.add(body! as Map<String, Object?>);
    }
    final answer = await _backend.handle(
      method,
      path,
      query: query,
      body: body,
    );
    final start = sourceStart;
    if (start == null || method != 'GET' || path != '/sessions/s1') {
      return answer;
    }
    return {
      ...answer! as Map<String, Object?>,
      'start_time': jakartaIso(start),
      'end_time': jakartaIso(start.add(const Duration(hours: 2))),
      'confirmation_deadline': jakartaIso(
        start.subtract(const Duration(hours: 3)),
      ),
    };
  }
}

Future<_Transport> _openCreate(
  WidgetTester tester,
  String location, {
  DateTime? sourceStart,
}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  final transport = _Transport(backend, sourceStart: sourceStart);
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: transport),
        ),
        authProvider.overrideWith(
          () => AuthNotifier(const Ready(sampleUserId)),
        ),
        fixedLocation(),
      ],
      child: const TikumApp(),
    ),
  );
  await tester.pumpAndSettle();
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go(location);
  await tester.pumpAndSettle();
  return transport;
}

/// Picks [day] of the month shown for Start time, keeping the time.
Future<void> _pickStartDay(WidgetTester tester, String day) async {
  final field = find.widgetWithText(SessionPickerField, 'Start time');
  await tester.ensureVisible(field);
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(day));
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
}

/// The Start time box showing [startDayTime], e.g. "Mon 17 Nov, 19:00".
Finder _when(String startDayTime) => find.descendant(
  of: find.widgetWithText(SessionPickerField, 'Start time'),
  matching: find.text(startDayTime),
);

/// Opens the More options fold (reserved spots, auto-cancel, deadline).
Future<void> _openMore(WidgetTester tester) async {
  await tester.ensureVisible(find.text('More options'));
  await tester.tap(find.text('More options'));
  await tester.pumpAndSettle();
}

/// Picks [value] for the confirmation deadline, under More options.
Future<void> _pickDeadline(WidgetTester tester, String value) async {
  await _openMore(tester);
  final field = find.widgetWithText(
    SessionPickerField,
    'Confirmation deadline',
  );
  await tester.ensureVisible(field);
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(value).last);
  await tester.pumpAndSettle();
}

/// Close, then Save as draft in "Leave without creating?".
Future<void> _saveDraft(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel('Close'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Save as draft'));
  await tester.pumpAndSettle();
}

Finder _deadlineField(String value) => find.descendant(
  of: find.widgetWithText(SessionPickerField, 'Confirmation deadline'),
  matching: find.text(value),
);

void main() {
  // app-structure.md § Host again: the first week that is at least 1 hour
  // away, on the device's "now" (BB-04-17).
  group('Host again moves the start', () {
    setUp(() {
      // Tue 8 Dec 2026, 02:00 Asia/Jakarta.
      debugTikumNowOverride = DateTime.utc(2026, 12, 7, 19);
    });
    tearDown(() => debugTikumNowOverride = null);

    testWidgets('a week on from a source that ended yesterday, keeping '
        "the source's deadline", (tester) async {
      final transport = await _openCreate(
        tester,
        '/create/new?hostAgain=s1',
        // Mon 7 Dec 2026, 15:00 Asia/Jakarta.
        sourceStart: DateTime.utc(2026, 12, 7, 8),
      );

      expect(_when('Mon 14 Dec, 15:00'), findsOneWidget);
      // 3 hours, as on the source, not the 24-hour default.
      expect(_deadlineField('3 hours before start'), findsOneWidget);

      await tester.tap(find.text('Create session').last);
      await tester.pumpAndSettle();
      final body = transport.posts.single;
      expect(body['start_time'], '2026-12-14T15:00:00+07:00');
      expect(body['confirmation_deadline'], '2026-12-14T12:00:00+07:00');
    });

    testWidgets('a week on from a source less than 1 hour away', (
      tester,
    ) async {
      await _openCreate(
        tester,
        '/create/new?hostAgain=s1',
        // Tue 8 Dec 2026, 02:30 Asia/Jakarta: 30 minutes from now.
        sourceStart: DateTime.utc(2026, 12, 7, 19, 30),
      );

      expect(_when('Tue 15 Dec, 02:30'), findsOneWidget);
    });

    testWidgets("the default deadline when the source's would have passed", (
      tester,
    ) async {
      await _openCreate(
        tester,
        '/create/new?hostAgain=s1',
        // Tue 1 Dec 2026, 04:00 Asia/Jakarta: today 04:00 is 2 hours away,
        // and the source's 3 hours before it is already past.
        sourceStart: DateTime.utc(2026, 11, 30, 21),
      );

      expect(_when('Tue 8 Dec, 04:00'), findsOneWidget);
      expect(_deadlineField('3 hours before start'), findsNothing);
      // The default for a start under 48 hours away.
      expect(_deadlineField('1 hour before start'), findsOneWidget);
    });
  });

  // app-structure.md § Create session: 24 hours before the start for a
  // session at least 48 hours away, else 1 hour (BB-04-13). "Now" is the
  // sample clock, Fri 14 Nov 2025, 19:30.
  group('the confirmation deadline default', () {
    testWidgets('is 24 hours for a start 71.5 hours away', (tester) async {
      final transport = await _openCreate(tester, '/create/new');
      // The default start, tomorrow 19:00, is 23.5 hours away.
      expect(_deadlineField('1 hour before start'), findsOneWidget);

      await _pickStartDay(tester, '17');

      expect(_when('Mon 17 Nov, 19:00'), findsOneWidget);
      expect(_deadlineField('24 hours before start'), findsOneWidget);

      await _saveDraft(tester);
      final body = transport.posts.single;
      expect(body['start_time'], '2025-11-17T19:00:00+07:00');
      expect(body['confirmation_deadline'], isNull);

      // Reopened, the draft still follows the default for its start.
      GoRouter.of(tester.element(find.byType(Scaffold).first))
          .go('/create/new?draft=${body['id']}');
      await tester.pumpAndSettle();
      expect(_deadlineField('24 hours before start'), findsOneWidget);
      await _pickStartDay(tester, '16');
      expect(_deadlineField('1 hour before start'), findsOneWidget);
    });

    testWidgets('is 1 hour for a start 47.5 hours away', (tester) async {
      await _openCreate(tester, '/create/new');

      await _pickStartDay(tester, '16');

      expect(_when('Sun 16 Nov, 19:00'), findsOneWidget);
      expect(_deadlineField('1 hour before start'), findsOneWidget);
    });

    testWidgets('a picked deadline stays when the start changes', (
      tester,
    ) async {
      await _openCreate(tester, '/create/new');
      await _pickDeadline(tester, '3 hours before start');

      await _pickStartDay(tester, '17');

      expect(_when('Mon 17 Nov, 19:00'), findsOneWidget);
      expect(_deadlineField('3 hours before start'), findsOneWidget);
    });

    testWidgets('picked in a draft is saved, and stays when the start '
        'changes', (tester) async {
      final transport = await _openCreate(tester, '/create/new');
      await _pickStartDay(tester, '17');
      await _saveDraft(tester);
      Future<void> reopen() async {
        GoRouter.of(tester.element(find.byType(Scaffold).first))
            .go('/create/new?draft=${transport.posts.single['id']}');
        await tester.pumpAndSettle();
      }

      await reopen();
      await _pickDeadline(tester, '24 hours before start');
      await _saveDraft(tester);

      await reopen();
      await _pickStartDay(tester, '16');
      expect(_deadlineField('24 hours before start'), findsOneWidget);
    });
  });
}
