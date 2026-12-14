import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/main.dart';

import 'test_app.dart';

/// Records the requests on live routes and answers them from the sample
/// backend. With [memberCount], Sunmori Crew has that many members.
class _RecordingTransport implements ApiTransport {
  _RecordingTransport(this._backend, {this.memberCount});

  final SampleBackend _backend;
  final int? memberCount;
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
    final count = memberCount;
    if (count == null || method != 'GET' || path != '/chats/c-sunmori') {
      return answer;
    }
    return {...answer! as Map<String, Object?>, 'member_count': count};
  }
}

/// Opens Add members of Sunmori Crew: Bima, Raka, Lina, Dimas, Sari and me.
Future<_RecordingTransport> _openAddMembers(
  WidgetTester tester, {
  int? memberCount,
}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  final transport = _RecordingTransport(backend, memberCount: memberCount);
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
      .push('/chat/c-sunmori');
  await tester.pumpAndSettle();

  await tester.tap(find.bySemanticsLabel('More options'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Add members'));
  await tester.pumpAndSettle();
  return transport;
}

/// The friends Add members offers.
final _friendRows = find.byWidgetPredicate(
  (w) =>
      w.key is ValueKey<String> &&
      (w.key! as ValueKey<String>).value.startsWith('group-friend-'),
);

void main() {
  // chats.md § POST /chats/{id}/members: a group has at most 50 members.
  testWidgets('a group of 49 takes one more member', (tester) async {
    final transport = await _openAddMembers(tester, memberCount: 49);
    expect(_friendRows, findsAtLeast(2));

    await tester.tap(_friendRows.at(0));
    await tester.pump();
    await tester.tap(_friendRows.at(1));
    await tester.pump();
    expect(
      find.text('A group chat can have up to 50 members.'),
      findsOneWidget,
    );
    await tester.pumpAndSettle(const Duration(seconds: 5));

    transport.calls.clear();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    final post = transport.calls.singleWhere(
      (c) => c.$1 == 'POST' && c.$2 == '/chats/c-sunmori/members',
    );
    expect((post.$3! as Map)['user_ids'], hasLength(1));
  });

  // chats.md: members of a group chat can add their friends.
  testWidgets('a group member adds a friend from the chat options', (
    tester,
  ) async {
    // Tika is a friend who isn't in Sunmori Crew.
    final transport = await _openAddMembers(tester);

    expect(find.text('Raka'), findsNothing); // already a member
    await tester.tap(find.text('Tika'));
    await tester.pumpAndSettle();
    transport.calls.clear();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();

    final post = transport.calls.singleWhere(
      (c) => c.$1 == 'POST' && c.$2 == '/chats/c-sunmori/members',
    );
    expect(post.$3, {
      'user_ids': ['u-tika'],
    });
    expect(find.text('Add members'), findsNothing);
  });
}
