import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/clock.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/feedback.dart'
    show TikumActionBar, TikumDialog, TikumNotice, runOnce;
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/labels.dart';
import 'package:tikum/core/widgets/ticket.dart'
    show TikumFeeSummary, TikumSessionTicket;
import 'package:tikum/features/participants/manage_participants_screen.dart';
import 'package:tikum/features/sessions/session_detail_screen.dart';

import 'test_app.dart';

/// Fixtures are read synchronously from disk (flutter test runs in the
/// package root), so loading completes inside the fake-async test zone.
TikumApi _testApi() => TikumApi(
  backend: SampleBackend(
    loadAsset: (key) async => File(key).readAsStringSync(),
  ),
);

/// [_testApi] with [edit] applied to the rows of each fixture list, named
/// by file ("participations", "invitations", ...).
TikumApi _editedApi(void Function(String name, List<Object?> rows) edit) =>
    TikumApi(
      backend: SampleBackend(
        loadAsset: (key) async {
          final data = jsonDecode(File(key).readAsStringSync());
          if (data is! List<Object?>) return jsonEncode(data);
          edit(key.split('/').last.replaceAll('.json', ''), data);
          return jsonEncode(data);
        },
      ),
    );

Map<String, Object?> _row(List<Object?> rows, String id) =>
    rows.cast<Map<String, Object?>>().firstWhere((r) => r['id'] == id);

Map<String, Object?> _invitation(String sessionId, String status) => {
  'id': 'inv-test-$sessionId',
  'session_id': sessionId,
  'user_id': 'u-alvin',
  'source': 'friend',
  'status': status,
  'sent_at': '2025-11-14T08:00:00+07:00',
};

/// The host rejected my request to join s15.
void _reject(String name, List<Object?> rows) {
  if (name != 'participations') return;
  rows.add({
    'id': 'p-test-rejected',
    'session_id': 's15',
    'user_id': 'u-alvin',
    'status': 'rejected',
    'joined_at': null,
    'attended': null,
  });
}

/// I never joined [sessionIds].
void _notJoined(String name, List<Object?> rows, Set<String> sessionIds) {
  if (name != 'participations') return;
  rows.removeWhere(
    (r) =>
        (r as Map)['user_id'] == 'u-alvin' &&
        sessionIds.contains(r['session_id']),
  );
}

final _notice = find.byType(TikumNotice);

Future<void> _pumpDetail(
  WidgetTester tester,
  String id, {
  TikumApi? api,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiProvider.overrideWithValue(api ?? _testApi())],
      child: MaterialApp(
        theme: tikumTheme(),
        home: SessionDetailScreen(sessionId: id),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The tags on the ticket.
Map<String, TikumTagStyle> _tags(WidgetTester tester) => {
  for (final tag in tester.widgetList<TikumTag>(find.byType(TikumTag)))
    tag.label: tag.style,
};

/// Answers live routes from the sample backend, but refuses every
/// invitation answer with 409, as the API does for an expired invitation.
/// After that, GET /sessions/{id} has no `my_invitation`.
class _ExpiredInvitationTransport implements ApiTransport {
  _ExpiredInvitationTransport(this._backend);

  final SampleBackend _backend;
  final gets = <String>[];
  bool _refused = false;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'PATCH' && path.startsWith('/invitations/')) {
      _refused = true;
      throw const TikumApiException(
        409,
        'This invitation has expired',
        code: 'INVITATION_EXPIRED',
      );
    }
    if (method == 'GET') gets.add(path);
    final json = await _backend.handle(method, path, query: query, body: body);
    if (_refused && method == 'GET' && path.startsWith('/sessions/')) {
      return {...json! as Map<String, Object?>, 'my_invitation': null};
    }
    return json;
  }
}

/// Answers like the sample backend, but refuses every join with 409 while
/// [full], as the API does when the session filled up meanwhile. A GET of a
/// path in [down] fails as without a connection.
class _FullTransport implements ApiTransport {
  _FullTransport(this._backend);

  final SampleBackend _backend;
  bool full = true;
  final down = <String>{};

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'GET' && down.contains(path)) {
      throw const TikumApiException(0, connectionErrorMessage);
    }
    if (full && method == 'POST' && path.endsWith('/join')) {
      throw const TikumApiException(
        409,
        'This session is full',
        code: 'SESSION_FULL',
      );
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// Counts GET /sessions/{id}. An action's answer is as the API's: it sends
/// no location, so its `distance_km` is from the Home area, 99 km here.
/// Refuses every join with 409 while [full].
class _ActionTransport implements ApiTransport {
  _ActionTransport(this._backend);

  final SampleBackend _backend;
  bool full = false;
  int sessionGets = 0;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (full && path.endsWith('/join')) {
      throw const TikumApiException(
        409,
        'This session is full',
        code: 'SESSION_FULL',
      );
    }
    final json = await _backend.handle(method, path, query: query, body: body);
    if (method == 'GET') {
      if (RegExp(r'^/sessions/[^/]+$').hasMatch(path)) sessionGets++;
      return json;
    }
    return {...json! as Map<String, Object?>, 'distance_km': 99.0};
  }
}

/// Answers from the sample backend once [hold] completes for a POST, and
/// refuses to open a declined invitation again. While [stalled], a GET gets
/// no answer at all.
class _SlowTransport implements ApiTransport {
  _SlowTransport(this._backend);

  final SampleBackend _backend;
  final hold = Completer<void>();
  bool stalled = false;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'POST') await hold.future;
    if (stalled && method == 'GET') await Completer<void>().future;
    if (body case {'status': 'pending'}) {
      throw const TikumApiException(409, 'This invitation has expired');
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

void main() {
  testWidgets('s11: Leave stays open while it saves', (tester) async {
    final backend = SampleBackend(
      loadAsset: (key) async => File(key).readAsStringSync(),
    );
    final transport = _SlowTransport(backend);
    await _pumpDetail(
      tester,
      's11',
      api: TikumApi(backend: backend, live: transport),
    );
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'misclick');
    await tester.tap(find.text('Leave').hitTestable());
    await tester.pump();

    await tester.tapAt(const Offset(5, 5)); // the scrim
    await tester.pump(const Duration(seconds: 1));
    await tester.binding.handlePopRoute(); // Android's Back
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Stay'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Leave Badminton Doubles?'), findsOneWidget);

    transport.hold.complete();
    await tester.pumpAndSettle();
    expect(find.text('Leave Badminton Doubles?'), findsNothing);
    expect(find.text('You left Badminton Doubles'), findsOneWidget);
  });

  // The action's answer is the whole updated session, so the page shows it
  // without asking for the session again.
  for (final (name, id, taps, reason, shown) in [
    ('Join', 's26', ['Join', 'Join session'], null, 'Leave'),
    (
      'Request to join',
      's15',
      ['Request to join', 'Send request'],
      null,
      'Cancel request',
    ),
    (
      'Cancel request',
      's15',
      ['Request to join', 'Send request', 'Cancel request'],
      null,
      'Request to join',
    ),
    ('Leave', 's11', ['Leave', 'Leave'], 'misclick', 'Request to join'),
    ('Accept & join', 's4', ['Accept & join'], null, 'Leave'),
    ('Decline', 's4', ['Decline'], null, 'Join'),
    ('Undo of a decline', 's4', ['Decline', 'Undo'], null, 'Accept & join'),
  ]) {
    testWidgets("$id: $name shows the action's own answer", (tester) async {
      tester.view.physicalSize = const Size(1236, 2751);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final backend = fileBackedBackend();
      final transport = _ActionTransport(backend);
      await _pumpDetail(
        tester,
        id,
        api: TikumApi(backend: backend, live: transport),
      );
      final distance = find.textContaining(RegExp(r' · [\d.]+ km'));
      final km = tester.widget<Text>(distance).data;

      for (final label in taps) {
        if (reason != null && find.byType(TextField).evaluate().isNotEmpty) {
          await tester.enterText(find.byType(TextField), reason);
        }
        await tester.tap(find.textContaining(label).hitTestable().last);
        await tester.pumpAndSettle();
      }

      expect(find.textContaining(shown).hitTestable(), findsOneWidget);
      expect(tester.widget<Text>(distance).data, km);
      expect(transport.sessionGets, 1);
    });
  }

  testWidgets('s26: a refused Join loads the session again', (tester) async {
    final backend = fileBackedBackend();
    final transport = _ActionTransport(backend)..full = true;
    await _pumpDetail(
      tester,
      's26',
      api: TikumApi(backend: backend, live: transport),
    );
    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Join session'));
    await tester.pumpAndSettle();

    expect(find.text('This session is full'), findsOneWidget);
    expect(transport.sessionGets, 2);
  });

  // It stayed open, without a way out, for as long as the page reloaded.
  testWidgets("s11: Leave closes when a reload under way doesn't end", (
    tester,
  ) async {
    final backend = SampleBackend(
      loadAsset: (key) async => File(key).readAsStringSync(),
    );
    final transport = _SlowTransport(backend)..hold.complete();
    await _pumpDetail(
      tester,
      's11',
      api: TikumApi(backend: backend, live: transport),
    );
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'misclick');
    transport.stalled = true;
    ProviderScope.containerOf(tester.element(find.byType(SessionDetailScreen)))
        .invalidate(sessionProvider('s11'));
    await tester.pump();
    await tester.tap(find.text('Leave').hitTestable());
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('Leave Badminton Doubles?'), findsNothing);
    expect(find.text('You left Badminton Doubles'), findsOneWidget);
  });

  // The page closed while the session failed to load again. What waited for
  // it waited for good, and Join, Accept and Chat did nothing until the app
  // was restarted.
  testWidgets('s26: Join works again after leaving a failing page', (
    tester,
  ) async {
    final backend = fileBackedBackend();
    final transport = _FullTransport(backend);
    await pumpTikumApp(
      tester,
      api: TikumApi(backend: backend, live: transport),
    );
    final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
    Future<void> join() async {
      unawaited(router.push('/session/s26'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Join'));
      await tester.pumpAndSettle();
      if (transport.full) transport.down.add('/sessions/s26');
      await tester.tap(find.text('Join session'));
    }

    await join();
    await tester.pump(const Duration(milliseconds: 100));
    router.pop();
    // Frame by frame, so the page is gone before the last retry is due.
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(await runOnce(() async {}), isTrue);

    transport
      ..full = false
      ..down.clear();
    await join();
    await tester.pumpAndSettle();
    expect(find.textContaining('You joined'), findsOneWidget);
  });

  testWidgets('s4: a refused Undo of Decline says why', (tester) async {
    final backend = SampleBackend(
      loadAsset: (key) async => File(key).readAsStringSync(),
    );
    await _pumpDetail(
      tester,
      's4',
      api: TikumApi(backend: backend, live: _SlowTransport(backend)),
    );
    await tester.tap(find.text('Decline'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(find.text('This invitation has expired'), findsOneWidget);
  });

  testWidgets('s11: Leave session shows the split-total price change', (
    tester,
  ) async {
    await _pumpDetail(tester, 's11');

    expect(find.text('Leave'), findsOneWidget);
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();

    expect(find.text('Leave Badminton Doubles?'), findsOneWidget);
    expect(find.text('The others will pay more'), findsOneWidget);
    expect(find.text('Rp62.5k → Rp71.5k / person'), findsOneWidget);
    expect(find.text('Stay'), findsOneWidget);
    expect(find.text('Leave').hitTestable(), findsOneWidget);

    // The reason is required.
    await tester.tap(find.text('Leave').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text("Tell the host why you're leaving"), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'misclick');
    await tester.tap(find.text('Leave').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('You left Badminton Doubles'), findsOneWidget);
    expect(find.text('Leave'), findsNothing);
  });

  testWidgets('s15: Request to join confirms, then becomes Cancel request', (
    tester,
  ) async {
    await _pumpDetail(tester, 's15');

    expect(find.text('Request to join'), findsOneWidget);
    await tester.tap(find.text('Request to join'));
    await tester.pumpAndSettle();

    // The confirmation popup over the page; Cancel joins nothing.
    final popup = find.byType(TikumDialog);
    expect(popup, findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(popup, findsNothing);
    expect(find.text('Request to join'), findsOneWidget);

    await tester.tap(find.text('Request to join'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send request'));
    await tester.pumpAndSettle();

    expect(find.text('Cancel request'), findsOneWidget);
    expect(find.text('Request to join'), findsNothing);
    final cancel = find.widgetWithText(TikumButton, 'Cancel request');
    expect(
      tester.widget<TikumButton>(cancel).variant,
      TikumButtonVariant.secondaryDestructive,
    );
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.text('Request to join'), findsOneWidget);
  });

  testWidgets('s4: Accept & join becomes Leave session', (tester) async {
    await _pumpDetail(tester, 's4');

    expect(find.text('Accept & join'), findsOneWidget);
    await tester.tap(find.text('Accept & join'));
    await tester.pumpAndSettle();

    expect(find.text('Leave'), findsOneWidget);
    expect(find.text('Accept & join'), findsNothing);
  });

  // BB-03-04: the page reads the session again after a refusal.
  testWidgets('s4: a refused Accept & join reloads the page', (tester) async {
    final backend = SampleBackend(
      loadAsset: (key) async => File(key).readAsStringSync(),
    );
    final transport = _ExpiredInvitationTransport(backend);
    await _pumpDetail(
      tester,
      's4',
      api: TikumApi(backend: backend, live: transport),
    );
    expect(find.text('INVITED'), findsOneWidget);
    expect(transport.gets.where((p) => p == '/sessions/s4'), hasLength(1));

    await tester.tap(find.text('Accept & join'));
    await tester.pumpAndSettle();

    expect(find.text('This invitation has expired'), findsOneWidget);
    expect(transport.gets.where((p) => p == '/sessions/s4'), hasLength(2));
    expect(find.text('INVITED'), findsNothing);
    expect(find.text('Accept & join'), findsNothing);
  });

  // BB-KL-01: add_2_calendar answers false when no calendar app takes the
  // insert intent.
  testWidgets('s11: Add to calendar says when no calendar opens', (
    tester,
  ) async {
    const channel = MethodChannel('add_2_calendar');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var opened = true;
    messenger.setMockMethodCallHandler(channel, (call) async => opened);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await _pumpDetail(tester, 's11');

    Future<void> addToCalendar() async {
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is TikumIcon && w.icon == TikumIcons.more,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add to calendar'));
      await tester.pumpAndSettle();
    }

    await addToCalendar();
    expect(find.text("Couldn't open the calendar"), findsNothing);

    opened = false;
    await addToCalendar();
    expect(find.text("Couldn't open the calendar"), findsOneWidget);
  });

  // app-structure.md § Session page: one notice, with the sentence a refused
  // join gives, and no button.
  group("when I can't join, the notice says why:", () {
    for (final (reason, id, edit) in [
      ('This session is full', 's4-full', null),
      (
        'The confirmation deadline has passed',
        's4-full',
        (String name, List<Object?> rows) {
          if (name == 'sessions') {
            _row(rows, 's4-full')['sample_now'] = '2025-11-16T05:30:00+07:00';
          }
        },
      ),
      (
        "Only the host's friends can join this session",
        's26',
        (String name, List<Object?> rows) {
          if (name == 'sessions') _row(rows, 's26')['privacy'] = 'friend_only';
        },
      ),
      // BB-02-07: participation.md § POST /sessions/{id}/join, check 6.
      ('The host declined your request to join', 's15', _reject),
      // s21 Chess Meetup ended on Thu 13 Nov.
      (
        'The confirmation deadline has passed',
        's21',
        (String name, List<Object?> rows) => _notJoined(name, rows, {'s21'}),
      ),
    ]) {
      testWidgets('$id: $reason', (tester) async {
        await _pumpDetail(
          tester,
          id,
          api: edit == null ? null : _editedApi(edit),
        );

        expect(tester.widget<TikumNotice>(_notice).title, reason);
        expect(find.byType(TikumActionBar), findsNothing);
      });
    }
  });

  testWidgets('a rejected requester can still accept an invitation', (
    tester,
  ) async {
    final api = _editedApi((name, rows) {
      _reject(name, rows);
      if (name == 'invitations') rows.add(_invitation('s15', 'pending'));
    });
    await _pumpDetail(tester, 's15', api: api);

    expect(find.text('Accept & join'), findsOneWidget);
    expect(_notice, findsNothing);
  });

  // BB-02-08 / UC-08 2a: the chat is for members only, and it stays their
  // main button whatever became of the session.
  group('Chat', () {
    for (final (what, id) in const [
      ('ended', 's21'),
      ('cancelled', 's20'),
      ('moved', 's5'),
    ]) {
      testWidgets('is the only button of a member once $what', (tester) async {
        await _pumpDetail(tester, id);

        final bar = tester.widget<TikumActionBar>(find.byType(TikumActionBar));
        expect((bar.secondaryLabel, bar.primaryLabel), (null, 'Chat'));
      });

      testWidgets('is not offered to a non-member once $what', (tester) async {
        await _pumpDetail(
          tester,
          id,
          api: _editedApi((name, rows) => _notJoined(name, rows, {id})),
        );

        expect(_notice, findsOneWidget);
        expect(find.byType(TikumActionBar), findsNothing);
      });
    }
  });

  group('the reason of a cancelled session', () {
    testWidgets('is a sentence when Tikum cancelled it', (tester) async {
      await _pumpDetail(tester, 's20');

      expect(find.text('Reason: Too few people joined'), findsOneWidget);
    });

    testWidgets('is as the host wrote it', (tester) async {
      final api = _editedApi((name, rows) {
        if (name == 'sessions') {
          _row(rows, 's20')['cancel_reason'] = 'Lapangan tutup';
        }
      });
      await _pumpDetail(tester, 's20', api: api);

      expect(find.text('This session was cancelled'), findsOneWidget);
      expect(find.text('Reason: Lapangan tutup'), findsOneWidget);
    });
  });

  // app-structure.md § Session page: the same parts in the same order.
  for (final (what, id) in const [
    ('I can join', 's26'),
    ('requested', 's15-requested'),
    ('invited', 's4'),
    ('joined', 's11'),
    ('full', 's4-full'),
    ('ended', 's21'),
    ('cancelled', 's20'),
    ('moved', 's5'),
  ]) {
    testWidgets('$what: the page keeps its parts in order', (tester) async {
      await _pumpDetail(tester, id);

      final parts = [
        if (_notice.evaluate().isNotEmpty) _notice,
        find.byType(TikumSessionTicket),
        find.byType(TikumFeeSummary),
        find.text("Who's going"),
        find.text('About'),
        find.text('Report host'),
      ];
      final tops = [for (final part in parts) tester.getTopLeft(part).dy];
      expect(tops, [...tops]..sort());
      expect(find.textContaining('Deadline: '), findsOneWidget);
    });
  }

  // Two names, always the same way round: me, my friends, the host.
  for (final (id, caption) in const [
    ('s11', 'You, Raka and 6 others'),
    ('s15', 'Raka, Tika and 3 others'),
    ('s14', 'Andre and 1 other'),
    ('s20', 'You and Nadia'),
  ]) {
    testWidgets("$id: who's going reads $caption", (tester) async {
      await _pumpDetail(tester, id);

      expect(find.text(caption), findsOneWidget);
    });
  }

  // BB-02-13 (D1 = A): Rp500.000, min 5, 5 taken (2 joined + 3 reserved).
  testWidgets('Join confirmation says the split share drops once you join', (
    tester,
  ) async {
    final api = _editedApi((name, rows) {
      if (name == 'sessions') {
        _row(rows, 's14')
          ..['fee_amount'] = 500000
          ..['min_participants'] = 5
          ..['max_participants'] = 10
          ..['reserved_slots'] = 3;
      }
    });
    await _pumpDetail(tester, 's14', api: api);

    // The page shows the current share.
    expect(find.text('Rp100k / person'), findsOneWidget);
    await tester.tap(find.text('Request to join'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(TikumDialog),
        matching: find.text('Your share drops to Rp83.4k'),
      ),
      findsOneWidget,
    );
  });

  // Rp400.000, min 4, 2 joined: the third still pays a quarter.
  testWidgets(
    'Join confirmation of a split under its minimum is the question',
    (tester) async {
      final api = _editedApi((name, rows) {
        if (name == 'sessions') _row(rows, 's14')['min_participants'] = 4;
      });
      await _pumpDetail(tester, 's14', api: api);

      await tester.tap(find.text('Request to join'));
      await tester.pumpAndSettle();
      expect(find.byType(TikumDialog), findsOneWidget);
      expect(find.textContaining('Your share drops'), findsNothing);
    },
  );

  testWidgets('s26: Join opens a popup and joins on confirm', (tester) async {
    await _pumpDetail(tester, 's26');

    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();
    expect(find.byType(TikumDialog), findsOneWidget);

    await tester.tap(find.text('Join session'));
    await tester.pumpAndSettle();
    expect(find.byType(TikumDialog), findsNothing);
    expect(find.textContaining('You joined'), findsOneWidget);
    expect(find.text('Join'), findsNothing);
  });

  testWidgets('s26: a refused join closes the popup and says why', (
    tester,
  ) async {
    final backend = SampleBackend(
      loadAsset: (key) async => File(key).readAsStringSync(),
    );
    await _pumpDetail(
      tester,
      's26',
      api: TikumApi(backend: backend, live: _FullTransport(backend)),
    );

    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Join session'));
    await tester.pumpAndSettle();

    expect(find.byType(TikumDialog), findsNothing);
    expect(find.text('This session is full'), findsOneWidget);
    expect(find.textContaining('You joined'), findsNothing);
  });

  // app-structure.md § Moved to a new session: the new session is a normal
  // session page with a link back.
  group('the new session of a moved one', () {
    testWidgets('reads like any invitation, then like any joined session', (
      tester,
    ) async {
      await _pumpDetail(tester, 's24');

      expect(find.text('INVITED'), findsOneWidget);
      expect(find.text('Deadline: Sun 30 Nov, 06:00'), findsOneWidget);
      expect(find.text("Who's going"), findsOneWidget);
      expect(find.text('About'), findsOneWidget);
      expect(find.text('Moved from an earlier session  ›'), findsOneWidget);

      await tester.tap(find.text('Accept & join'));
      await tester.pumpAndSettle();
      expect(find.text('Moved from an earlier session  ›'), findsOneWidget);
    });

    testWidgets('links back for someone who was never invited', (tester) async {
      final api = _editedApi((name, rows) {
        if (name == 'invitations') {
          rows.removeWhere((r) => (r as Map)['session_id'] == 's24');
        }
      });
      await _pumpDetail(tester, 's24', api: api);

      expect(find.text('INVITED'), findsNothing);
      expect(find.text('Moved from an earlier session  ›'), findsOneWidget);
    });
  });

  // app-structure.md § Session page, Status tag.
  group('the status tag', () {
    tearDown(() => debugTikumNowOverride = null);

    for (final (what, id, tags) in const [
      ('open to anyone', 's2', {'OPEN': TikumTagStyle.open}),
      ('by request', 's14', {'REQUEST TO JOIN': TikumTagStyle.open}),
      ('requested', 's15-requested', {'REQUESTED': TikumTagStyle.strong}),
      ('full', 's4-full', <String, TikumTagStyle>{}),
      (
        'cancelled after I joined',
        's20',
        {'JOINED': TikumTagStyle.strong, 'CANCELLED': TikumTagStyle.alert},
      ),
      (
        'moved after I joined',
        's5',
        {'JOINED': TikumTagStyle.strong, 'MOVED': TikumTagStyle.outline},
      ),
      ('expired invite', 's10-expired', {'EXPIRED': TikumTagStyle.alert}),
    ]) {
      testWidgets('$what: $tags', (tester) async {
        await _pumpDetail(tester, id);

        expect(_tags(tester), tags);
      });
    }

    testWidgets('by request, once the host declined mine', (tester) async {
      await _pumpDetail(tester, 's15', api: _editedApi(_reject));

      expect(_tags(tester), {'REQUEST TO JOIN': TikumTagStyle.outline});
    });

    testWidgets('past the deadline nobody reads Open', (tester) async {
      debugTikumNowOverride = DateTime.utc(2025, 11, 15, 8, 30);
      await _pumpDetail(tester, 's2');

      expect(_tags(tester), isEmpty);
    });

    testWidgets('running reads Ongoing for the host too', (tester) async {
      await _pumpDetail(tester, 's1');

      expect(_tags(tester), {
        'HOST': TikumTagStyle.strong,
        'ONGOING': TikumTagStyle.ongoing,
      });
    });
  });

  group('expired invitation', () {
    testWidgets('a session I can still join shows Join and no notice', (
      tester,
    ) async {
      final api = _editedApi((name, rows) {
        if (name == 'invitations') rows.add(_invitation('s26', 'expired'));
      });
      await _pumpDetail(tester, 's26', api: api);

      expect(_notice, findsNothing);
      expect(find.text('Join'), findsOneWidget);
    });

    testWidgets('a session past its deadline gives the reason', (tester) async {
      await _pumpDetail(tester, 's10-expired');

      expect(find.text('Your invitation expired'), findsOneWidget);
      expect(find.text('The confirmation deadline has passed'), findsOneWidget);
      expect(find.byType(TikumActionBar), findsNothing);
    });

    // s4-full's deadline, Sun 16 Nov, is still ahead.
    testWidgets('a full session says it is full, not a date', (tester) async {
      final api = _editedApi((name, rows) {
        if (name == 'invitations') rows.add(_invitation('s4-full', 'expired'));
      });
      await _pumpDetail(tester, 's4-full', api: api);

      expect(find.text('Your invitation expired'), findsOneWidget);
      expect(find.text('This session is full'), findsOneWidget);
    });

    testWidgets('joining after it expired shows the joined view', (
      tester,
    ) async {
      final api = _editedApi((name, rows) {
        if (name == 'invitations') rows.add(_invitation('s11', 'expired'));
      });
      await _pumpDetail(tester, 's11', api: api);

      expect(find.text('Leave'), findsOneWidget);
      expect(find.text('Your invitation expired'), findsNothing);
    });
  });

  /// The session page on a router with the participant list and a stand-in
  /// profile page, which shows "profile <id>".
  Future<void> pumpRouted(WidgetTester tester, String id) async {
    final router = GoRouter(
      initialLocation: '/session/$id',
      routes: [
        GoRoute(
          path: '/session/:id',
          builder: (context, state) =>
              SessionDetailScreen(sessionId: state.pathParameters['id']!),
        ),
        GoRoute(
          path: '/session/:id/participants',
          builder: (context, state) =>
              ManageParticipantsScreen(sessionId: state.pathParameters['id']!),
        ),
        GoRoute(
          path: '/user/:id',
          builder: (context, state) =>
              Text('profile ${state.pathParameters['id']}'),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(_testApi())],
        child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('s4: tapping the host opens their profile', (tester) async {
    await pumpRouted(tester, 's4');

    await tester.ensureVisible(find.text('Hosted by Tika'));
    await tester.tap(find.text('Hosted by Tika'));
    await tester.pumpAndSettle();
    expect(find.text('profile u-tika'), findsOneWidget);
  });

  // participation.md § GET /sessions/{id}/participants: `joined` is for
  // anyone who can see the session, not only the host.
  group('participant list', () {
    Future<void> openList(WidgetTester tester, String id) async {
      await pumpRouted(tester, id);
      // The label is followed by the section's own text (title, count,
      // caption), which screen readers read with it.
      final section = find.bySemanticsLabel(RegExp("^See who's going"));
      await tester.ensureVisible(section);
      await tester.tap(section);
      await tester.pumpAndSettle();
    }

    testWidgets('s11: a participant sees everyone who joined', (tester) async {
      await openList(tester, 's11');

      expect(find.text('8 of 10 spots taken'), findsOneWidget);
      for (final name in [
        'Raka Pratama',
        'Rizky',
        'Sinta',
        'Tomi',
        'Wulan',
        'Dita Wulandari',
        'Iko',
      ]) {
        expect(find.text(name), findsOneWidget, reason: name);
      }
      expect(find.text('Alvin Wijaya (you)'), findsOneWidget);
      expect(find.text('HOST'), findsOneWidget);
      expect(find.bySemanticsLabel('Message Rizky'), findsOneWidget);
      expect(find.bySemanticsLabel('Message Alvin'), findsNothing);
      // Inviting is the host's.
      expect(find.text('Invite friends'), findsNothing);
    });

    testWidgets('s4: a visitor sees all 12 names', (tester) async {
      await openList(tester, 's4');

      expect(find.text('12 of 30 spots taken'), findsOneWidget);
      for (final name in [
        'Tika',
        'Dimas',
        'Maya',
        'Nina',
        'Putri',
        'Rani',
        'Rizky',
        'Sinta',
        'Tomi',
        'Wulan',
        'Ayu',
        'Bayu',
      ]) {
        expect(find.text(name), findsOneWidget, reason: name);
      }
      expect(find.textContaining('(you)'), findsNothing);
    });
  });
}
