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

/// Answers from the sample backend; message sends wait for [holdSend],
/// then throw the next of [failures].
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  final failures = <Object>[];
  Completer<void>? holdSend;
  int sends = 0;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'POST' && path.endsWith('/messages')) {
      sends++;
      await holdSend?.future;
      if (failures.isNotEmpty) throw failures.removeAt(0);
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

/// Bubbles showing [text] (the field may show it too).
Finder _bubbleWith(String text) => find.descendant(
  of: find.byType(TikumChatBubble),
  matching: find.text(text),
);

/// Bubbles still on their way (a clock in their meta).
final _pending = find.byWidgetPredicate(
  (w) => w is TikumChatBubble && w.status == TikumMessageStatus.pending,
);

/// The status icon in the bubble showing [text].
Iterable<TikumIcons> _statusIcons(WidgetTester tester, String text) => tester
    .widgetList<TikumIcon>(
      find.descendant(
        of: find.ancestor(
          of: _bubbleWith(text),
          matching: find.byType(TikumChatBubble),
        ),
        matching: find.byType(TikumIcon),
      ),
    )
    .map((i) => i.icon);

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
  testWidgets('bubble shows immediately as Sending…', (tester) async {
    final transport = await _pumpChat(tester);
    final hold = transport.holdSend = Completer<void>();
    await _type(tester, _text);

    await tester.tap(_sendButton);
    await tester.pump();

    expect(transport.sends, 1);
    expect(_bubbleWith(_text), findsOneWidget);
    expect(_pending, findsOneWidget);
    // A clock inside the bubble, no "Sending…" line under it.
    expect(find.text('Sending…'), findsNothing);
    expect(_statusIcons(tester, _text), contains(TikumIcons.clock));
    final bubble = tester.widget<TikumChatBubble>(
      find.ancestor(
        of: _bubbleWith(_text),
        matching: find.byType(TikumChatBubble),
      ),
    );
    expect(bubble.pending, isTrue);
    expect(bubble.isMe, isTrue);

    // It rises in from the bottom right.
    final entrance = find.ancestor(
      of: _bubbleWith(_text),
      matching: find.byType(TikumMessageEntrance),
    );
    expect(entrance, findsOneWidget);
    expect(
      tester.widget<TikumMessageEntrance>(entrance).from,
      TikumEntrance.mine,
    );

    hold.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('pending becomes sent', (tester) async {
    final transport = await _pumpChat(tester);
    final hold = transport.holdSend = Completer<void>();
    await _type(tester, _text);
    await tester.tap(_sendButton);
    await tester.pump();
    expect(_pending, findsOneWidget);

    hold.complete();
    await tester.pumpAndSettle();

    expect(_bubbleWith(_text), findsOneWidget);
    expect(_pending, findsNothing);
    final bubble = tester.widget<TikumChatBubble>(
      find.ancestor(
        of: _bubbleWith(_text),
        matching: find.byType(TikumChatBubble),
      ),
    );
    expect(bubble.pending, isFalse);
    expect(bubble.status, TikumMessageStatus.sent);
    expect(_statusIcons(tester, _text), contains(TikumIcons.check));
    expect(_statusIcons(tester, _text), isNot(contains(TikumIcons.clock)));
  });

  // The outbox keeps a message that wasn't sent: it leaves the Sending…
  // state, at full opacity, with an alert icon.
  testWidgets('failure turns the pending bubble into Not sent', (tester) async {
    final transport = await _pumpChat(tester);
    final hold = transport.holdSend = Completer<void>();
    transport.failures.add(const TikumApiException(0, "Couldn't send."));
    await _type(tester, _text);
    await tester.tap(_sendButton);
    await tester.pump();
    expect(_pending, findsOneWidget);

    hold.complete();
    await tester.pumpAndSettle();

    expect(_bubbleWith(_text), findsOneWidget);
    final bubble = tester.widget<TikumChatBubble>(
      find.ancestor(
        of: _bubbleWith(_text),
        matching: find.byType(TikumChatBubble),
      ),
    );
    expect(bubble.pending, isFalse);
    expect(bubble.status, TikumMessageStatus.failed);
    expect(bubble.onRetry, isNotNull);
    expect(_statusIcons(tester, _text), contains(TikumIcons.alert));
    expect(_pending, findsNothing);
    expect(find.text("Couldn't send."), findsOneWidget);

    await tester.pump(const Duration(seconds: 5)); // the toast leaves
    await tester.pumpAndSettle();
  });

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
