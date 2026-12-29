import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/models/json.dart';
import 'package:tikum/core/providers.dart';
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

Finder _ticket(String id) => find.byKey(ValueKey('notification-$id'));

void main() {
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
      top(_ticket('n-s11-price')),
      top(find.text('Earlier')),
      // Read, though sent later.
      top(_ticket('n-s11-reminder')),
    ];
    expect(tops, [...tops]..sort());
  });

  // Nothing else shows an invitation, so reading it isn't enough.
  testWidgets(
    'a read invitation stays under New until its session answers it',
    (tester) async {
      final backend = fileBackedBackend();
      await _pumpNotifications(tester, _RecordingTransport(backend), backend);
      final invitation = _ticket('n-s10-invited');
      double top(Finder finder) => tester.getTopLeft(finder).dy;
      expect(top(invitation), lessThan(top(find.text('Earlier'))));

      await tester.tap(invitation);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Accept & join'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();

      expect(top(invitation), greaterThan(top(find.text('Earlier'))));
    },
  );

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
