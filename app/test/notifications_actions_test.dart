import 'dart:async' show Completer;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/clock.dart';
import 'package:tikum/core/models/json.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/features/auth/auth_state.dart';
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

  /// A PATCH waits for it.
  Future<void>? held;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    calls.add((method, path, query, body));
    if (method == 'PATCH') await held;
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
          () => AuthNotifier(const AuthState(signedIn: true)),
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
    'session': {...asJson(template['session']), 'id': 's19'},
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

  // The second card's tap did nothing until the first one had its answer.
  testWidgets('two cards answered right after each other both go through', (
    tester,
  ) async {
    final backend = fileBackedBackend();
    final transport = await _joinRequestTransport(backend);
    await _pumpNotifications(tester, transport, backend);
    final sent = Completer<void>();
    transport
      ..held = sent.future
      ..calls.clear();

    await tester.tap(find.text('Approve').first);
    await tester.pump();
    await tester.tap(find.text('Accept & join').first);
    await tester.pump();
    sent.complete();
    await tester.pumpAndSettle();

    expect(
      transport.calls
          .where((c) => c.$1 == 'PATCH' && c.$4.toString().contains('status'))
          .map((c) => c.$4),
      [
        {'status': 'joined'},
        {'status': 'accepted'},
      ],
    );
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
