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
/// backend.
class _RecordingTransport implements ApiTransport {
  _RecordingTransport(this._backend);

  final SampleBackend _backend;
  final calls = <(String, String, Object?)>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) {
    calls.add((method, path, body));
    return _backend.handle(method, path, query: query, body: body);
  }
}

void main() {
  // chats.md: members of a group chat can add their friends.
  testWidgets('a group member adds a friend from the chat options', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1236, 2751);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final backend = fileBackedBackend();
    final transport = _RecordingTransport(backend);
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
    // Sunmori Crew: Bima, Raka, Lina, Dimas, Sari and me. Tika is a friend
    // who isn't in it.
    GoRouter.of(tester.element(find.byType(Scaffold).first))
        .push('/chat/c-sunmori');
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add members'));
    await tester.pumpAndSettle();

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
