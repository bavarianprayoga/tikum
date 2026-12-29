import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/clock.dart';
import 'package:tikum/core/models/json.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/main.dart';

import 'test_app.dart';

/// Records the requests on live routes and answers them from the sample
/// backend; [fake] may answer instead, [edit] may change an answer.
class _RecordingTransport implements ApiTransport {
  _RecordingTransport(this._backend, {this.edit, this.fake});

  final SampleBackend _backend;
  final Object? Function(String path, Map<String, String>? query, Object?)?
  edit;
  final Object? Function(String path, Map<String, String>? query)? fake;
  final calls = <(String, String, Map<String, String>?, Object?)>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    calls.add((method, path, query, body));
    final faked = fake?.call(path, query);
    if (faked != null) return faked;
    final answer = await _backend.handle(
      method,
      path,
      query: query,
      body: body,
    );
    return edit?.call(path, query, answer) ?? answer;
  }
}

Future<void> _pumpNotifications(
  WidgetTester tester,
  _RecordingTransport transport,
  SampleBackend backend,
) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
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
  GoRouter.of(tester.element(find.byType(Scaffold).first))
      .push('/notifications');
  await tester.pumpAndSettle();
}

/// Adds a pending request from Raka to s19, which the signed-in user hosts,
/// to "Waiting for you" (notifications.md: refs.requester_id on
/// join_request). Call it before moving the clock: the request is built on
/// the first action notification of the sample's 14 Nov.
Future<_RecordingTransport> _joinRequestTransport(SampleBackend backend) async {
  const needsAction = {'tab': 'sessions', 'needs_action': 'true'};
  final template = asJsonList(
    asJson(
      await backend.handle('GET', '/notifications', query: needsAction),
    )['items'],
  ).first;
  final request = {
    ...template,
    'id': 'n-s19-request',
    'type': 'join_request',
    'content': 'Raka asked to join.',
    'is_read': false,
    // Starts before the others that wait, so it's the card with buttons.
    'session': {
      ...asJson(template['session']),
      'id': 's19',
      'start_time': '2025-11-14T20:00:00+07:00',
    },
    'refs': {'requester_id': 'u-raka'},
  };
  return _RecordingTransport(
    backend,
    edit: (path, query, answer) {
      if (path != '/notifications' ||
          query?['tab'] != 'sessions' ||
          query?['needs_action'] != 'true') {
        return null;
      }
      final json = asJson(answer);
      return {
        ...json,
        'items': [request, ...asJsonList(json['items'])],
      };
    },
  );
}

/// Leaves the under-minimum session out of "Waiting for you", so two
/// invitations wait: Morning Run 5K, then Padel for Beginners.
Object? _onlyInvitations(
  String path,
  Map<String, String>? query,
  Object? answer,
) {
  if (path != '/notifications' || query?['needs_action'] != 'true') return null;
  final json = asJson(answer);
  return {
    ...json,
    'items': [
      for (final n in asJsonList(json['items']))
        if (n['type'] != 'under_minimum') n,
    ],
  };
}

void main() {
  testWidgets('a join request needing action offers Approve and Decline', (
    tester,
  ) async {
    final backend = fileBackedBackend();
    final transport = await _joinRequestTransport(backend);
    await _pumpNotifications(tester, transport, backend);

    final card = find.byKey(const ValueKey('action-n-s19-request'));
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text('Accept & join')),
      findsNothing,
    );
    expect(
      find.descendant(of: card, matching: find.text('Decline')),
      findsOneWidget,
    );

    transport.calls.clear();
    await tester.tap(find.descendant(of: card, matching: find.text('Approve')));
    await tester.pumpAndSettle();

    final patch = transport.calls.singleWhere(
      (c) => c.$1 == 'PATCH' && c.$2 == '/sessions/s19/participants/u-raka',
    );
    expect(patch.$4, {'status': 'joined'});
  });

  // Unread session updates were mixed with the read ones under Earlier.
  testWidgets('unread session updates stay under New while the tab is open', (
    tester,
  ) async {
    final backend = fileBackedBackend();
    late final _RecordingTransport transport;
    bool markedRead() =>
        transport.calls.any((c) => c.$2 == '/notifications/read');
    transport = _RecordingTransport(
      backend,
      edit: (path, query, answer) {
        if (path != '/notifications' || query?['tab'] != 'sessions') {
          return null;
        }
        final json = asJson(answer);
        return {
          ...json,
          'items': [
            if (query?['needs_action'] == 'false')
              for (final n in asJsonList(json['items']))
                n['type'] == 'price_changed' && !markedRead()
                    ? {...n, 'is_read': false}
                    : n,
          ],
        };
      },
    );
    await _pumpNotifications(tester, transport, backend);

    expect(markedRead(), isTrue);
    double top(Finder finder) => tester.getTopLeft(finder).dy;
    final tops = [
      top(find.text('New')),
      top(find.textContaining('Now Rp62.5k per person')),
      top(find.text('Earlier')),
      // Read, though sent later.
      top(find.textContaining('Starts Sat 15 Nov, 19:00')),
    ];
    expect(tops, [...tops]..sort());
  });

  // The API sends the newest first: Morning Run 5K's invitation.
  testWidgets('only the waiting session that starts first has its buttons', (
    tester,
  ) async {
    final backend = fileBackedBackend();
    await _pumpNotifications(tester, _RecordingTransport(backend), backend);

    final cancel = find.text('Cancel session');
    final ticket = find.byKey(const ValueKey('notification-n-s4-invited'));
    expect(cancel, findsOneWidget);
    expect(find.text('Accept & join'), findsNothing);
    expect(
      tester.getTopLeft(cancel).dy,
      lessThan(tester.getTopLeft(ticket).dy),
    );
  });

  testWidgets('answering the top card gives the next one its buttons', (
    tester,
  ) async {
    final backend = fileBackedBackend();
    final transport = _RecordingTransport(backend, edit: _onlyInvitations);
    await _pumpNotifications(tester, transport, backend);
    final padel = find.byKey(const ValueKey('action-n-s10-invited'));
    expect(padel, findsNothing);

    await tester.tap(find.text('Accept & join'));
    await tester.pumpAndSettle();
    expect(padel, findsOneWidget);
    // Unread when the tab opened, but not new once answered.
    expect(find.text('New'), findsNothing);
    await tester.tap(find.text('Accept & join'));
    await tester.pumpAndSettle();

    expect(
      transport.calls
          .where((c) => c.$1 == 'PATCH' && c.$2.startsWith('/invitations/'))
          .map((c) => c.$4),
      [
        {'status': 'accepted'},
        {'status': 'accepted'},
      ],
    );
    expect(find.text('Waiting for you'), findsNothing);
  });

  // As on Manage participants: s19's deadline is Sat 22 Nov 09:00 Jakarta
  // = 02:00 UTC; pending requests expire then.
  testWidgets('after the deadline a join request can only be rejected', (
    tester,
  ) async {
    final backend = fileBackedBackend();
    final transport = await _joinRequestTransport(backend);
    debugTikumNowOverride = DateTime.utc(2025, 11, 22, 2, 30);
    addTearDown(() => debugTikumNowOverride = null);
    await _pumpNotifications(tester, transport, backend);

    final card = find.byKey(const ValueKey('action-n-s19-request'));
    TikumButton button(String label) => tester.widget<TikumButton>(
      find.descendant(
        of: card,
        matching: find.widgetWithText(TikumButton, label),
      ),
    );
    expect(
      find.descendant(
        of: card,
        matching: find.textContaining('Approve before'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: card,
        matching: find.text('Requests expired at the deadline'),
      ),
      findsOneWidget,
    );
    expect(button('Approve').onPressed, isNull);
    expect(button('Decline').onPressed, isNotNull);
  });

  testWidgets('an Undo of a declined invitation that fails says so', (
    tester,
  ) async {
    final backend = fileBackedBackend();
    late final _RecordingTransport transport;
    transport = _RecordingTransport(
      backend,
      fake: (path, _) {
        if (path.startsWith('/invitations/') &&
            asJson(transport.calls.last.$4)['status'] == 'pending') {
          throw const TikumApiException(409, 'This session is full.');
        }
        return null;
      },
      edit: _onlyInvitations,
    );
    await _pumpNotifications(tester, transport, backend);

    await tester.tap(find.text('Decline').first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Invitation declined'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('This session is full.'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgets('the list loads the next page of notifications (next_cursor)', (
    tester,
  ) async {
    final backend = fileBackedBackend();
    Json? older;
    final transport = _RecordingTransport(
      backend,
      fake: (path, query) =>
          path == '/notifications' && query?['cursor'] == 'c2'
          ? {
              'items': [older],
              'next_cursor': null,
              'unread_counts': {'sessions': 0, 'friends': 0, 'system': 0},
            }
          : null,
      edit: (path, query, answer) {
        if (path != '/notifications' ||
            query?['tab'] != 'sessions' ||
            query?['needs_action'] != 'false' ||
            query?['cursor'] != null) {
          return null;
        }
        final json = asJson(answer);
        older = {
          ...asJson(asJsonList(json['items']).first),
          'id': 'n-older',
          'content': 'An older notification',
        };
        return {...json, 'next_cursor': 'c2'};
      },
    );
    await _pumpNotifications(tester, transport, backend);
    await tester.scrollUntilVisible(
      find.text('An older notification'),
      300,
      scrollable: find.byType(Scrollable).first,
    );

    expect(
      transport.calls.where(
        (c) => c.$2 == '/notifications' && c.$3?['cursor'] == 'c2',
      ),
      hasLength(1),
    );
    expect(find.text('An older notification'), findsOneWidget);
  });
}
