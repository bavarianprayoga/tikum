import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/models/json.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/main.dart';

import 'test_app.dart';

/// Records the requests on live routes and answers them from the sample
/// backend; [edit] may change an answer.
class _RecordingTransport implements ApiTransport {
  _RecordingTransport(this._backend, {this.edit});

  final SampleBackend _backend;
  final Object? Function(String path, Map<String, String>? query, Object?)?
  edit;
  final calls = <(String, String, Object?)>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    calls.add((method, path, body));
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
      ],
      child: const TikumApp(),
    ),
  );
  await tester.pumpAndSettle();
  GoRouter.of(tester.element(find.byType(Scaffold).first))
      .push('/notifications');
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a join request needing action offers Approve and Reject', (
    tester,
  ) async {
    final backend = fileBackedBackend();
    // A pending request from Raka to s19, which the signed-in user hosts
    // (notifications.md: refs.requester_id on join_request).
    final transport = _RecordingTransport(
      backend,
      edit: (path, query, answer) {
        if (path != '/notifications' ||
            query?['tab'] != 'sessions' ||
            query?['needs_action'] != 'true') {
          return null;
        }
        final json = asJson(answer);
        final items = asJsonList(json['items']);
        return {
          ...json,
          'items': [
            {
              ...items.first,
              'id': 'n-s19-request',
              'type': 'join_request',
              'content': 'Raka asked to join.',
              'is_read': false,
              'session': {...asJson(items.first['session']), 'id': 's19'},
              'refs': {'requester_id': 'u-raka'},
            },
            ...items,
          ],
        };
      },
    );
    await _pumpNotifications(tester, transport, backend);

    final card = find.byKey(const ValueKey('action-n-s19-request'));
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text('Accept & join')),
      findsNothing,
    );
    expect(
      find.descendant(of: card, matching: find.text('Reject')),
      findsOneWidget,
    );

    transport.calls.clear();
    await tester.tap(find.descendant(of: card, matching: find.text('Approve')));
    await tester.pumpAndSettle();

    final patch = transport.calls.singleWhere(
      (c) => c.$1 == 'PATCH' && c.$2 == '/sessions/s19/participants/u-raka',
    );
    expect(patch.$3, {'status': 'joined'});
  });
}
