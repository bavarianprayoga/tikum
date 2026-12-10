import 'package:flutter/rendering.dart' show RenderAnimatedOpacity;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/models/chat_message.dart';
import 'package:tikum/core/models/profile_summary.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/features/chats/chat_screen.dart';

import '../test_app.dart';

/// Answers every request from the sample backend.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async => _backend.handle(method, path, query: query, body: body);
}

const _chatId = 'c-s1';
const _pillText = 'New messages ↓';
const _pillLabel = 'New messages, scroll to latest';
const _pillKey = ValueKey('chat-new-messages-pill');

const _raka = ProfileSummary(id: 'u-raka-test', name: 'Raka', username: 'raka');

ChatMessage _message(int i, String text) => ChatMessage(
  id: 'm-test-$i',
  chatRoomId: _chatId,
  sender: _raka,
  sentAt: DateTime(2026, 12, 10, 9).add(Duration(minutes: i)),
  content: text,
);

/// The chat with 60 messages from Raka (enough to scroll well past
/// 200 px); [messages] is what the messages provider returns on each load.
Future<List<ChatMessage>> _pumpChat(
  WidgetTester tester, {
  bool reduced = false,
}) async {
  final messages = [for (var i = 0; i < 60; i++) _message(i, 'Message $i')];
  final backend = fileBackedBackend();
  final router = GoRouter(
    initialLocation: '/chat/$_chatId',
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
          TikumApi(backend: backend, live: _Transport(backend)),
        ),
        chatMessagesProvider(_chatId)
            .overrideWith((ref) async => List.of(messages)),
      ],
      child: MaterialApp.router(
        theme: tikumTheme(),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return messages;
}

ScrollPosition _position(WidgetTester tester) => tester
    .state<ScrollableState>(
      find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position;

/// Raka sends [text]; the messages reload.
Future<void> _arrive(
  WidgetTester tester,
  List<ChatMessage> messages,
  String text,
) async {
  messages.add(_message(messages.length, text));
  ProviderScope.containerOf(tester.element(find.byType(ChatScreen)))
      .invalidate(chatMessagesProvider(_chatId));
  // Reload, notify, then build the pill.
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

double _opacity(WidgetTester tester) => tester
    .renderObject<RenderAnimatedOpacity>(find.byKey(_pillKey))
    .opacity
    .value;

double _pillTop(WidgetTester tester) =>
    tester.getTopLeft(find.text(_pillText)).dy;

Future<void> _scrollUp(WidgetTester tester) async {
  _position(tester).jumpTo(800);
  await tester.pump();
}

void main() {
  testWidgets('pill appears only when scrolled up', (tester) async {
    final semantics = tester.ensureSemantics();
    final messages = await _pumpChat(tester);

    // At the bottom the new message is in view: no pill.
    await _arrive(tester, messages, 'At the bottom');
    await tester.pumpAndSettle();
    expect(_opacity(tester), 0);
    expect(find.semantics.byLabel(_pillLabel), findsNothing);

    await _scrollUp(tester);
    await _arrive(tester, messages, 'While scrolled up');
    expect(_position(tester).pixels, 800);

    // It slides up and fades in: sample frames until part-way.
    final tops = <double>[];
    double? midOpacity;
    for (var i = 0; i < 30 && midOpacity == null; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      tops.add(_pillTop(tester));
      final o = _opacity(tester);
      if (o > 0 && o < 1) midOpacity = o;
    }
    expect(midOpacity, isNotNull, reason: 'the pill should be fading in');

    await tester.pumpAndSettle();
    final settled = _pillTop(tester);
    expect(_opacity(tester), 1);
    expect(tops.first, greaterThan(settled), reason: 'it rises into place');
    expect(tops.first - settled, lessThanOrEqualTo(16));
    expect(find.semantics.byLabel(_pillLabel), findsOne);
    expect(
      tester.getSemantics(find.text(_pillText)),
      isSemantics(isButton: true, label: _pillLabel),
    );
    semantics.dispose();
  });

  testWidgets('my own message does not show the pill', (tester) async {
    final messages = await _pumpChat(tester);
    await _scrollUp(tester);
    messages.add(
      ChatMessage(
        id: 'm-mine',
        chatRoomId: _chatId,
        sender: _raka,
        sentAt: DateTime(2026, 12, 10, 11),
        content: 'Mine',
        isMine: true,
      ),
    );
    ProviderScope.containerOf(tester.element(find.byType(ChatScreen)))
        .invalidate(chatMessagesProvider(_chatId));
    await tester.pumpAndSettle();
    expect(_opacity(tester), 0);
  });

  testWidgets('tap scrolls to bottom and hides', (tester) async {
    final semantics = tester.ensureSemantics();
    final messages = await _pumpChat(tester);
    await _scrollUp(tester);
    await _arrive(tester, messages, 'Look at this');
    await tester.pumpAndSettle();
    expect(_opacity(tester), 1);

    await tester.tap(find.text(_pillText));
    await tester.pump();

    // It scrolls there (not a jump: 800 px is under 2000).
    double? mid;
    for (var i = 0; i < 30 && mid == null; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final p = _position(tester).pixels;
      if (p > 0 && p < 800) mid = p;
    }
    expect(mid, isNotNull, reason: 'the list should be part-way down');

    await tester.pumpAndSettle();
    expect(_position(tester).pixels, 0);
    expect(_opacity(tester), 0);
    expect(find.semantics.byLabel(_pillLabel), findsNothing);
    expect(find.text('Look at this'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('manual scroll to bottom hides', (tester) async {
    final messages = await _pumpChat(tester);
    await _scrollUp(tester);
    await _arrive(tester, messages, 'Hello');
    await tester.pumpAndSettle();
    expect(_opacity(tester), 1);

    // Reversed list: dragging up goes toward the newest message.
    await tester.drag(find.byType(ListView).first, const Offset(0, -1000));
    await tester.pumpAndSettle();
    expect(_position(tester).pixels, lessThanOrEqualTo(200));
    expect(_opacity(tester), 0);

    // Hidden, it takes no taps.
    final before = _position(tester).pixels;
    await tester.tap(find.text(_pillText), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(_position(tester).pixels, before);
  });

  testWidgets('reduced motion: no slide, visible at once', (tester) async {
    final semantics = tester.ensureSemantics();
    final messages = await _pumpChat(tester, reduced: true);
    await _scrollUp(tester);
    await _arrive(tester, messages, 'Quick');

    final top = _pillTop(tester);
    // Reduced motion keeps a fade of at most 100 ms (no slide).
    await tester.pump(const Duration(milliseconds: 100));
    expect(_opacity(tester), 1);
    expect(find.semantics.byLabel(_pillLabel), findsOne);

    await tester.pumpAndSettle();
    expect(_pillTop(tester), top);

    // The tap jumps.
    await tester.tap(find.text(_pillText));
    await tester.pump();
    expect(_position(tester).pixels, 0);
    semantics.dispose();
  });
}
