import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/features/chats/chat_screen.dart';

import '../test_app.dart';

/// Answers from the sample backend; message sends wait for [holdSend].
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  Completer<void>? holdSend;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'POST' && path.endsWith('/messages')) {
      await holdSend?.future;
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

Future<_Transport> _pumpChat(WidgetTester tester) async {
  final backend = fileBackedBackend();
  final transport = _Transport(backend);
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
  return transport;
}

final _sendButton = find.byWidgetPredicate(
  (w) => w is TikumIcon && w.icon == TikumIcons.send,
);

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(
    find.descendant(
      of: find.byType(TikumComposer),
      matching: find.byType(TextField),
    ),
    text,
  );
  await tester.pump();
}

const _text = 'On my way, five minutes';

void main() {
  testWidgets('pending bubble is announced', (tester) async {
    final semantics = tester.ensureSemantics();
    final transport = await _pumpChat(tester);
    final hold = transport.holdSend = Completer<void>();
    await _type(tester, _text);
    await tester.tap(_sendButton);
    await tester.pump();
    // The bubble rises in from opacity 0; it is announced once visible.
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.semantics.byLabel(RegExp('Sending')), findsWidgets);

    hold.complete();
    await tester.pumpAndSettle();
    expect(find.semantics.byLabel(RegExp('Sending')), findsNothing);
    semantics.dispose();
  });
}
