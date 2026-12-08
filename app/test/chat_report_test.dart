import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/features/chats/chat_screen.dart';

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
  testWidgets('reporting a message with Also block blocks its sender', (
    tester,
  ) async {
    final backend = fileBackedBackend();
    final transport = _RecordingTransport(backend);
    final router = GoRouter(
      initialLocation: '/chat/c-s1',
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
        overrides: [
          apiProvider.overrideWithValue(
            TikumApi(backend: backend, live: transport),
          ),
        ],
        child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    // m-s1-6 "See you at 7!" from Nadia (u-nadia).
    await tester.longPress(find.text('See you at 7!'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Report message'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Spam or scam'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Also block Nadia'));
    await tester.pumpAndSettle();
    transport.calls.clear();
    await tester.tap(find.text('Submit report'));
    await tester.pumpAndSettle();

    final report = transport.calls.indexWhere(
      (c) => c.$1 == 'POST' && c.$2 == '/reports',
    );
    final block = transport.calls.indexWhere(
      (c) => c.$1 == 'POST' && c.$2 == '/blocks',
    );
    expect(report, isNonNegative);
    expect(block, greaterThan(report));
    expect(transport.calls[block].$3, {'user_id': 'u-nadia'});
  });
}
