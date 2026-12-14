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
import 'package:tikum/core/widgets/chat_widgets.dart';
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
const _label = 'Scroll to latest';
const _fade = TikumJumpToLatest.fadeKey;

const _raka = ProfileSummary(id: 'u-raka-test', name: 'Raka', username: 'raka');

/// Before my last read in Board Game Night (13 Nov 20:15), so the chat
/// opens at the bottom without an unread divider.
ChatMessage _message(int i, String text) => ChatMessage(
  id: 'm-test-$i',
  chatRoomId: _chatId,
  sender: _raka,
  sentAt: DateTime.parse('2025-11-13T09:00:00+07:00').add(Duration(minutes: i)),
  content: text,
);

/// The chat with 60 messages from Raka (enough to scroll several screens);
/// the returned list is what the messages provider returns on each load.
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
            .overrideWithBuild((ref, _) async => List.of(messages)),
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
  // Reload, notify, then build the button.
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

double _opacity(WidgetTester tester) =>
    tester.renderObject<RenderAnimatedOpacity>(find.byKey(_fade)).opacity.value;

Finder get _button => find.byType(TikumJumpToLatest);

double _top(WidgetTester tester) => tester
    .getTopLeft(
      find.descendant(of: _button, matching: find.byType(GestureDetector)),
    )
    .dy;

/// The badge's count, or null without a badge.
String? _badge(WidgetTester tester) => tester
    .widgetList<Text>(find.descendant(of: _button, matching: find.byType(Text)))
    .map((t) => t.data)
    .firstOrNull;

Future<void> _scrollTo(WidgetTester tester, double offset) async {
  _position(tester).jumpTo(offset);
  await tester.pump();
}

void main() {
  testWidgets('the button shows once the list is half a screen up, without '
      'any arrival', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pumpChat(tester);
    final screen = _position(tester).viewportDimension;

    // At the bottom: hidden, not announced.
    expect(_position(tester).pixels, 0);
    expect(_opacity(tester), 0);
    expect(find.semantics.byLabel(_label), findsNothing);

    // Less than half a screen up: still hidden.
    await _scrollTo(tester, screen * 0.4);
    await tester.pumpAndSettle();
    expect(_opacity(tester), 0);

    // More than half: it rises 8 px and fades in.
    await _scrollTo(tester, screen * 0.6);
    final tops = <double>[];
    double? midOpacity;
    for (var i = 0; i < 30 && midOpacity == null; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      tops.add(_top(tester));
      final o = _opacity(tester);
      if (o > 0 && o < 1) midOpacity = o;
    }
    expect(midOpacity, isNotNull, reason: 'the button should be fading in');

    await tester.pumpAndSettle();
    final settled = _top(tester);
    expect(_opacity(tester), 1);
    expect(tops.first, greaterThan(settled), reason: 'it rises into place');
    expect(tops.first - settled, lessThanOrEqualTo(8));
    expect(_badge(tester), isNull);
    expect(find.semantics.byLabel(_label), findsOne);
    // A 48 px tap box at the bottom right of the list.
    final box = tester.getSize(
      find.descendant(of: _button, matching: find.byType(GestureDetector)),
    );
    expect(box, const Size(48, 48));
    final list = tester.getRect(find.byType(ListView));
    expect(tester.getCenter(_button).dx, greaterThan(list.center.dx));
    semantics.dispose();
  });

  testWidgets('messages arriving while scrolled up count on the badge', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final messages = await _pumpChat(tester);

    // At the bottom the new message is in view: no button, no badge.
    await _arrive(tester, messages, 'At the bottom');
    await tester.pumpAndSettle();
    expect(_opacity(tester), 0);
    expect(_badge(tester), isNull);

    await _scrollTo(tester, 800);
    await tester.pumpAndSettle();
    await _arrive(tester, messages, 'One');
    await tester.pumpAndSettle();
    expect(_position(tester).pixels, 800);
    expect(_badge(tester), '1');
    await _arrive(tester, messages, 'Two');
    await tester.pumpAndSettle();
    expect(_badge(tester), '2');
    expect(find.semantics.byLabel('$_label, 2 new'), findsOne);
    semantics.dispose();
  });

  testWidgets('my own message does not count', (tester) async {
    final messages = await _pumpChat(tester);
    await _scrollTo(tester, 800);
    messages.add(
      ChatMessage(
        id: 'm-mine',
        chatRoomId: _chatId,
        sender: _raka,
        sentAt: DateTime.parse('2025-11-13T11:00:00+07:00'),
        content: 'Mine',
        isMine: true,
      ),
    );
    ProviderScope.containerOf(tester.element(find.byType(ChatScreen)))
        .invalidate(chatMessagesProvider(_chatId));
    await tester.pumpAndSettle();
    expect(_badge(tester), isNull);
  });

  testWidgets('a tap scrolls to the newest message and hides it', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final messages = await _pumpChat(tester);
    await _scrollTo(tester, 800);
    await _arrive(tester, messages, 'Look at this');
    await tester.pumpAndSettle();
    expect(_opacity(tester), 1);

    await tester.tap(_button);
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
    expect(_badge(tester), isNull);
    expect(find.semantics.byLabel(RegExp(_label)), findsNothing);
    expect(find.text('Look at this'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('scrolling back to the bottom by hand hides it', (tester) async {
    final messages = await _pumpChat(tester);
    await _scrollTo(tester, 800);
    await _arrive(tester, messages, 'Hello');
    await tester.pumpAndSettle();
    expect(_opacity(tester), 1);

    // Reversed list: dragging up goes toward the newest message.
    await tester.drag(find.byType(ListView).first, const Offset(0, -1000));
    await tester.pumpAndSettle();
    expect(_position(tester).pixels, lessThanOrEqualTo(200));
    expect(_opacity(tester), 0);
    expect(_badge(tester), isNull);

    // Hidden, it takes no taps.
    final before = _position(tester).pixels;
    await tester.tap(_button, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(_position(tester).pixels, before);
  });

  testWidgets('reduced motion: no rise, visible at once; the tap jumps', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pumpChat(tester, reduced: true);
    await _scrollTo(tester, 800);

    final top = _top(tester);
    // Reduced motion keeps a fade of at most 100 ms (no rise).
    await tester.pump(const Duration(milliseconds: 100));
    expect(_opacity(tester), 1);
    expect(find.semantics.byLabel(_label), findsOne);

    await tester.pumpAndSettle();
    expect(_top(tester), top);

    await tester.tap(_button);
    await tester.pump();
    expect(_position(tester).pixels, 0);
    semantics.dispose();
  });
}
