import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/widgets/labels.dart' show TikumSectionTitle;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/clock.dart';
import 'package:tikum/core/models/models.dart' show Session;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/bars.dart' show TikumPageHeader;
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/rows.dart';
import 'package:tikum/core/widgets/ticket.dart' show TikumSessionTicket;
import 'package:tikum/features/chats/chat_screen.dart';
import 'package:tikum/features/participants/invite_friends_screen.dart';
import 'package:tikum/features/participants/manage_participants_screen.dart';
import 'package:tikum/features/participants/mark_attendance_screen.dart';
import 'package:tikum/features/sessions/host_session_view.dart';
import 'package:tikum/features/sessions/my_sessions_screen.dart';
import 'package:tikum/features/sessions/session_detail_screen.dart';

/// Fixtures are read synchronously from disk (flutter test runs in the
/// package root), so loading completes inside the fake-async test zone.
SampleBackend _testBackend() =>
    SampleBackend(loadAsset: (key) async => File(key).readAsStringSync());

TikumApi _testApi() => TikumApi(backend: _testBackend());

Future<void> _pump(WidgetTester tester, Widget home, {TikumApi? api}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiProvider.overrideWithValue(api ?? _testApi())],
      child: MaterialApp(theme: tikumTheme(), home: home),
    ),
  );
  await tester.pumpAndSettle();
}

/// Records the requests on live routes and answers them from the sample
/// backend, except [refuse]'s method and path, which throw its exception.
class _Transport implements ApiTransport {
  _Transport(this._backend, {this.refuse});

  final SampleBackend _backend;
  final (String, String, TikumApiException)? refuse;
  final calls = <(String, String)>[];

  /// Every POST waits for it.
  Completer<void>? hold;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    calls.add((method, path));
    if (method == 'POST') await hold?.future;
    final r = refuse;
    if (r != null && r.$1 == method && r.$2 == path) throw r.$3;
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// s19 Coffee Cupping (Sat 22 Nov, 10:00, hosted by the user) moved to a new
/// session: at the same start with another venue, or a week later.
Future<SampleBackend> _moveS19({required bool sameStart}) async {
  final backend = _testBackend();
  await backend.handle(
    'POST',
    '/sessions/s19/reschedule',
    body: {
      'start_time': sameStart
          ? '2025-11-22T10:00:00+07:00'
          : '2025-11-29T10:00:00+07:00',
      if (sameStart) 'place_name': 'Kopi Kenangan',
    },
  );
  return backend;
}

/// The archived chat of s19 (c-s19), on a router like the app's.
Future<void> _pumpChat(WidgetTester tester, SampleBackend backend) async {
  final router = GoRouter(
    initialLocation: '/chat/c-s19',
    routes: [
      GoRoute(
        path: '/chat/:id',
        builder: (context, state) =>
            ChatScreen(chatId: state.pathParameters['id']!),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiProvider.overrideWithValue(TikumApi(backend: backend))],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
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

    expect(find.text("Who's going"), findsOneWidget);
    expect(find.text('3 joined'), findsOneWidget);
    expect(find.text('2 requests waiting'), findsOneWidget);
    expect(find.text('Edit'), findsOneWidget);
  });

  testWidgets('s19: approving Andre moves him under Joined', (tester) async {
    await _pump(tester, const ManageParticipantsScreen(sessionId: 's19'));

    expect(find.text('Requests'), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(TikumSectionTitle, 'Requests'),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );
    expect(find.text('4 of 6 spots taken'), findsOneWidget);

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

    expect(find.text('Requests'), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(TikumSectionTitle, 'Requests'),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    expect(find.text('5 of 6 spots taken'), findsOneWidget);
    expect(find.text('Andre Putra'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Andre Putra')).dy,
      greaterThan(tester.getTopLeft(find.text('5 of 6 spots taken')).dy),
    );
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
      find.text('Pick a start time at least 1 hour from now.'),
      findsOneWidget,
    );
    final button = tester.widget<TikumButton>(
      find.widgetWithText(TikumButton, 'Reschedule'),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('s17: the cancel reason starts empty and is required', (
    tester,
  ) async {
    final backend = _testBackend();
    final transport = _Transport(backend);
    await _pump(
      tester,
      const SessionDetailScreen(sessionId: 's17'),
      api: TikumApi(backend: backend, live: transport),
    );

    await tester.tap(find.text('Cancel session'));
    await tester.pumpAndSettle();
    expect(find.text('Cancel Car Meetup?'), findsOneWidget);
    // The API also tells people who asked or were invited, so no count of
    // who joined.
    expect(
      find.text("We'll let everyone know and close the chat"),
      findsOneWidget,
    );
    expect(
      find.text('e.g. Not enough people could join this week'),
      findsOneWidget,
    );

    final dialog = find.byType(TikumDialog);
    await tester.tap(
      find.descendant(of: dialog, matching: find.text('Cancel session')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Add a reason for everyone who joined'), findsOneWidget);
    expect(find.text('Cancel Car Meetup?'), findsOneWidget);
    expect(find.text('Session cancelled'), findsNothing);
    expect(transport.calls, isNot(contains(('POST', '/sessions/s17/cancel'))));
    // The session is still under minimum (not cancelled).
    expect(find.text('Not enough participants yet'), findsOneWidget);
  });

  // sessions.md § POST /sessions/{id}/cancel: up to 300 characters, as a
  // reason to leave.
  testWidgets('s17: a cancel reason over 300 characters stays in the dialog', (
    tester,
  ) async {
    final backend = _testBackend();
    final transport = _Transport(backend);
    await _pump(
      tester,
      const SessionDetailScreen(sessionId: 's17'),
      api: TikumApi(backend: backend, live: transport),
    );

    await tester.tap(find.text('Cancel session'));
    await tester.pumpAndSettle();
    final dialog = find.byType(TikumDialog);
    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(TextField)),
      'a' * 301,
    );
    await tester.tap(
      find.descendant(of: dialog, matching: find.text('Cancel session')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Keep it to 300 characters'), findsOneWidget);
    expect(transport.calls, isNot(contains(('POST', '/sessions/s17/cancel'))));
  });

  testWidgets('s17: a refused reschedule shows the error in the sheet', (
    tester,
  ) async {
    final backend = _testBackend();
    final transport = _Transport(
      backend,
      refuse: (
        'POST',
        '/sessions/s17/reschedule',
        const TikumApiException(
          409,
          "You can't reschedule this session",
          code: 'SESSION_NOT_RESCHEDULABLE',
        ),
      ),
    );
    await _pump(
      tester,
      const SessionDetailScreen(sessionId: 's17'),
      api: TikumApi(backend: backend, live: transport),
    );
    await tester.tap(find.text('Reschedule'));
    await tester.pumpAndSettle();
    final sheet = find.byType(RescheduleSheet);
    // A week later (Sat 15 Nov, 14:00–16:00), as long as before.
    expect(find.text('Sat 22 Nov, 14:00'), findsOneWidget);
    expect(find.text('Sat 22 Nov, 16:00'), findsOneWidget);
    await tester.tap(
      find.descendant(of: sheet, matching: find.text('Reschedule')),
    );
    await tester.pumpAndSettle();

    expect(transport.calls, contains(('POST', '/sessions/s17/reschedule')));
    expect(sheet, findsOneWidget);
    expect(
      find.descendant(
        of: sheet,
        matching: find.text("You can't reschedule this session"),
      ),
      findsOneWidget,
    );
    // The page's toast would be painted under the sheet.
    expect(find.byType(SnackBar), findsNothing);
  });

  // They closed while saving, and the action went through without a message.
  group('s17: stays open while it saves:', () {
    for (final (name, open, submit, keep, done) in [
      (
        'Cancel session',
        'Cancel session',
        find.descendant(
          of: find.byType(TikumDialog),
          matching: find.text('Cancel session'),
        ),
        'Keep session',
        'Session cancelled',
      ),
      (
        'Reschedule',
        'Reschedule',
        find.descendant(
          of: find.byType(RescheduleSheet),
          matching: find.text('Reschedule'),
        ),
        'Reschedule Car Meetup',
        'New session created',
      ),
    ]) {
      testWidgets(name, (tester) async {
        final backend = _testBackend();
        final transport = _Transport(backend);
        await _pump(
          tester,
          const SessionDetailScreen(sessionId: 's17'),
          api: TikumApi(backend: backend, live: transport),
        );
        await tester.tap(find.text(open));
        await tester.pumpAndSettle();
        final reason = find.descendant(
          of: find.byType(TikumDialog),
          matching: find.byType(TextField),
        );
        if (reason.evaluate().isNotEmpty) {
          await tester.enterText(reason, 'Rain');
        }
        final hold = transport.hold = Completer<void>();
        await tester.tap(submit);
        await tester.pump();

        await tester.tapAt(const Offset(5, 5)); // the scrim
        await tester.pump(const Duration(seconds: 1));
        await tester.binding.handlePopRoute(); // Android's Back
        await tester.pump(const Duration(seconds: 1));
        // "Keep session", or the sheet pulled down by its title.
        await tester.tap(find.text(keep));
        await tester.pump(const Duration(seconds: 1));
        await tester.fling(find.text(keep), const Offset(0, 300), 2000);
        await tester.pump(const Duration(seconds: 1));
        expect(submit, findsOneWidget);

        hold.complete();
        await tester.pumpAndSettle();
        expect(submit, findsNothing);
        expect(find.text(done), findsOneWidget);
      });
    }
  });

  // It started above the keyboard, in the middle of the page, and came down
  // with it.
  testWidgets('s17: the toast after Cancel session waits for the keyboard', (
    tester,
  ) async {
    await _pump(
      tester,
      const SessionDetailScreen(sessionId: 's17'),
      api: TikumApi(backend: _testBackend()),
    );
    await tester.tap(find.text('Cancel session'));
    await tester.pumpAndSettle();
    final dialog = find.byType(TikumDialog);
    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(TextField)),
      'Rain',
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final submit = find.descendant(
      of: dialog,
      matching: find.text('Cancel session'),
    );
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(dialog, findsNothing);
    expect(find.text('Session cancelled'), findsNothing);

    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.text('Session cancelled'), findsOneWidget);
  });

  // app-structure.md § Moved to a new session: whatever the host changed,
  // every place says "moved", which stays true when the time didn't change.
  group('s19 moved to a new session', () {
    for (final (sameStart, changed) in const [
      (true, 'The venue changed'),
      (false, 'The time and deadline changed'),
    ]) {
      testWidgets(changed, (tester) async {
        final backend = await _moveS19(sameStart: sameStart);
        final old = Session.fromJson(
          (await backend.handle('GET', '/sessions/s19'))!
              as Map<String, Object?>,
        );
        expect(listNoteOf(old), 'Moved to a new session');

        await _pump(
          tester,
          const SessionDetailScreen(sessionId: 's19'),
          api: TikumApi(backend: backend),
        );
        expect(find.text('Moved to a new session'), findsOneWidget);
        expect(find.text(changed), findsOneWidget);
        expect(find.text('View new session'), findsOneWidget);
        expect(find.text('MOVED'), findsOneWidget);

        await _pumpChat(tester, backend);
        expect(find.text('Moved to a new session'), findsOneWidget);
        expect(find.text('View new session'), findsOneWidget);

        await _pump(
          tester,
          SessionDetailScreen(sessionId: old.rescheduledTo!.id),
          api: TikumApi(backend: backend),
        );
        expect(find.text('Moved from an earlier session  ›'), findsOneWidget);
      });
    }
  });

  // app-structure.md § The host's page: the same parts in every state. s19
  // Coffee Cupping: Sat 22 Nov, 10:00–12:00 Jakarta = 03:00–05:00 UTC,
  // deadline 09:00, 3 joined, 1 reserved, 4 needed, 2 requests.
  group("the host's page,", () {
    tearDown(() => debugTikumNowOverride = null);

    final before = DateTime.utc(2025, 11, 21, 2);
    final afterDeadline = DateTime.utc(2025, 11, 22, 2, 30);
    final during = DateTime.utc(2025, 11, 22, 4);
    final after = DateTime.utc(2025, 11, 22, 6);
    const newSession = {'id': 's-new', 'start_time': '2025-11-29T03:00:00Z'};

    for (final (
          state,
          now,
          changes,
          :tag,
          :notice,
          :requests,
          :attendance,
          :left,
        )
        in <
          (
            String,
            DateTime,
            Map<String, Object?>, {
            String? tag,
            String? notice,
            bool requests,
            bool attendance,
            String? left,
          })
        >[
          (
            'before the deadline',
            before,
            {},
            tag: 'REQUEST TO JOIN',
            notice: null,
            requests: true,
            attendance: false,
            left: 'Edit',
          ),
          (
            'full before the deadline',
            before,
            {'joined_count': 5},
            tag: null,
            notice: null,
            requests: true,
            attendance: false,
            left: 'Edit',
          ),
          (
            'confirmed',
            afterDeadline,
            {'status': 'confirmed'},
            tag: 'CONFIRMED',
            notice: null,
            requests: false,
            attendance: false,
            left: 'Edit',
          ),
          (
            'under the minimum',
            afterDeadline,
            {'joined_count': 2},
            tag: null,
            notice: 'Not enough participants yet',
            requests: false,
            attendance: false,
            left: 'Edit',
          ),
          (
            'under way',
            during,
            {'status': 'confirmed'},
            tag: 'ONGOING',
            notice: null,
            requests: false,
            attendance: true,
            left: null,
          ),
          (
            'ended',
            after,
            {'status': 'finished'},
            tag: 'ENDED',
            notice: null,
            requests: false,
            attendance: true,
            left: 'Host again',
          ),
          (
            'ended, 49 hours later',
            DateTime.utc(2025, 11, 24, 6),
            {'status': 'finished'},
            tag: 'ENDED',
            notice: null,
            requests: false,
            attendance: false,
            left: 'Host again',
          ),
          (
            'cancelled before the deadline',
            before,
            {'status': 'cancelled', 'cancel_reason': 'Rain'},
            tag: 'CANCELLED',
            notice: 'This session was cancelled',
            requests: false,
            attendance: false,
            left: null,
          ),
          (
            'moved before the deadline',
            before,
            {'status': 'rescheduled', 'rescheduled_to': newSession},
            tag: 'MOVED',
            notice: 'Moved to a new session',
            requests: false,
            attendance: false,
            left: null,
          ),
        ]) {
      testWidgets(state, (tester) async {
        debugTikumNowOverride = now;
        final backend = _testBackend();
        final s19 =
            (await backend.handle('GET', '/sessions/s19'))!
                as Map<String, Object?>;
        await _pump(
          tester,
          HostSessionView(session: Session.fromJson({...s19, ...changes})),
          api: TikumApi(backend: backend),
        );

        expect(
          [
            for (final (text, _)
                in tester
                    .widget<TikumSessionTicket>(find.byType(TikumSessionTicket))
                    .tags)
              text,
          ],
          ['HOST', ?tag],
        );
        expect(find.text('Deadline: Sat 22 Nov, 09:00'), findsOneWidget);
        final shown = find.byType(TikumNotice);
        expect(
          [
            if (shown.evaluate().isNotEmpty)
              tester.widget<TikumNotice>(shown).title,
          ],
          [?notice],
        );
        expect(
          [
            for (final card in tester.widgetList<TikumNavCard>(
              find.byType(TikumNavCard),
            ))
              (card.title, card.detail, card.extraDetail, card.badgeCount),
          ],
          [
            (
              "Who's going",
              '${changes['joined_count'] ?? 3} joined',
              requests ? '2 requests waiting' : null,
              requests ? 2 : null,
            ),
            if (attendance)
              ('Mark attendance', 'Until Mon 24 Nov, 12:00', null, null),
          ],
        );
        final bar = tester.widget<TikumActionBar>(find.byType(TikumActionBar));
        expect((bar.secondaryLabel, bar.primaryLabel), (left, 'Chat'));
        // The host had no way to see their own description.
        expect(find.text('About'), findsOneWidget);
        expect(find.text(s19['description']! as String), findsOneWidget);
      });
    }
  });

  // app-structure.md § Who's going.
  for (final (title, page) in [
    ("Who's going", const ManageParticipantsScreen(sessionId: 's19')),
    ('Attendance', const MarkAttendanceScreen(sessionId: 's19')),
    ('Invite friends', const InviteFriendsScreen(sessionId: 's19')),
  ]) {
    testWidgets('$title names the session and its start', (tester) async {
      await _pump(tester, page);
      final header = tester.widget<TikumPageHeader>(
        find.byType(TikumPageHeader),
      );
      expect(header.title, title);
      expect(header.subtitle, 'Coffee Cupping · Sat 22 Nov, 10:00');
    });
  }

  // s13 Futsal 5v5 is Raka's; the user joined it.
  testWidgets('a participant gets no requests and no Invite friends', (
    tester,
  ) async {
    await _pump(tester, const ManageParticipantsScreen(sessionId: 's13'));

    expect(find.textContaining('spots taken'), findsOneWidget);
    expect(find.text('Requests'), findsNothing);
    expect(find.text('Invite friends'), findsNothing);
  });

  // The API refuses invitations to a full session (participation.md § POST
  // /sessions/{id}/invitations). s1-full is the user's, 8 of 8.
  testWidgets('Invite friends goes when the session is full', (tester) async {
    await _pump(tester, const ManageParticipantsScreen(sessionId: 's1-full'));

    expect(find.text('This session is full'), findsOneWidget);
    expect(find.text('Requests'), findsOneWidget);
    expect(find.text('Invite friends'), findsNothing);
  });

  testWidgets("a full session gives a participant no host's notice", (
    tester,
  ) async {
    await _pump(tester, const ManageParticipantsScreen(sessionId: 's4-full'));

    expect(find.text('30 of 30 spots taken'), findsOneWidget);
    expect(find.text('This session is full'), findsNothing);
  });

  // BB-05-04: s19 Coffee Cupping (Request, hosted by the user), deadline
  // Sat 22 Nov 09:00 Jakarta = 02:00 UTC. Andre and Dita are pending.
  group('s19 requests', () {
    tearDown(() => debugTikumNowOverride = null);

    testWidgets('a refused approval loads the participants again', (
      tester,
    ) async {
      final backend = _testBackend();
      final transport = _Transport(
        backend,
        refuse: (
          'PATCH',
          '/sessions/s19/participants/u-andre',
          const TikumApiException(
            409,
            'This request was already answered',
            code: 'REQUEST_NOT_PENDING',
          ),
        ),
      );
      await _pump(
        tester,
        const ManageParticipantsScreen(sessionId: 's19'),
        api: TikumApi(backend: backend, live: transport),
      );
      int loads() => transport.calls
          .where((c) => c == ('GET', '/sessions/s19/participants'))
          .length;
      expect(loads(), 1);

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('request-u-andre')),
          matching: find.byWidgetPredicate(
            (w) => w is TikumIcon && w.icon == TikumIcons.check,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('This request was already answered'), findsOneWidget);
      expect(loads(), 2);
    });

    // app-structure.md § Who's going.
    testWidgets('requests and Invite friends go at the deadline', (
      tester,
    ) async {
      debugTikumNowOverride = DateTime.utc(2025, 11, 22, 1, 59);
      await _pump(tester, const ManageParticipantsScreen(sessionId: 's19'));

      expect(find.text('Approve before Sat 22 Nov, 09:00'), findsOneWidget);
      expect(find.byType(TikumApproveButtons), findsNWidgets(2));
      expect(find.text('Invite friends'), findsOneWidget);

      // The page is still open when the minute turns.
      debugTikumNowOverride = DateTime.utc(2025, 11, 22, 2);
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(find.text('Requests'), findsNothing);
      expect(find.byType(TikumApproveButtons), findsNothing);
      expect(find.text('Invite friends'), findsNothing);
      expect(find.text('4 of 6 spots taken'), findsOneWidget);
    });

    testWidgets('a session cancelled before its deadline has none', (
      tester,
    ) async {
      final backend = _testBackend();
      await backend.handle(
        'POST',
        '/sessions/s19/cancel',
        body: {'reason': 'Rain'},
      );
      await _pump(
        tester,
        const ManageParticipantsScreen(sessionId: 's19'),
        api: TikumApi(backend: backend),
      );

      expect(find.text('Requests'), findsNothing);
      expect(find.text('Invite friends'), findsNothing);
      expect(find.text('4 of 6 spots taken'), findsOneWidget);
    });
  });
}
