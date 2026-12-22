import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport, TikumApi;
import 'package:tikum/core/clock.dart' show tikumNow;
import 'package:tikum/core/models/models.dart'
    show ChatMessage, ChatRoom, ProfileSummary, asJson, asJsonList;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/features/chats/chat_screen.dart';

import 'test_app.dart';

/// Chat [chatId] on the sample data (signed in as Alvin); [messages]
/// replace its stored messages and [room] its room.
Future<void> _pumpChat(
  WidgetTester tester,
  String chatId, {
  List<ChatMessage>? messages,
  ChatRoom? room,
}) async {
  final router = GoRouter(
    initialLocation: '/chat/$chatId',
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
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(fileBackedApi()),
        if (messages != null)
          chatMessagesProvider(chatId)
              .overrideWithBuild((ref, _) async => List.of(messages)),
        if (room != null)
          chatProvider(chatId).overrideWithBuild((ref, _) => room),
      ],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

/// Answers from the sample backend; while [holdRoom] is set, GET
/// /chats/{id} waits for it, as on a slow network.
class _HeldRoom implements ApiTransport {
  _HeldRoom(this._backend);

  final SampleBackend _backend;
  Completer<void>? holdRoom;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'GET' && path == '/chats/c-dm-tika') await holdRoom?.future;
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// One bubble on its own, in a phone-wide column.
Future<void> _pumpBubble(WidgetTester tester, TikumChatBubble bubble) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: tikumTheme(),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [bubble]),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

const _tika = ProfileSummary(id: 'u-tika', name: 'Tika', username: 'tika');
const _alvin = ProfileSummary(
  id: 'u-alvin',
  name: 'Alvin Wijaya',
  username: 'alvin',
);

/// A message in Tika's chat at [time] on 8 Nov (before my last read).
ChatMessage _at(String id, String time, String text, {bool mine = false}) =>
    ChatMessage(
      id: id,
      chatRoomId: 'c-dm-tika',
      sender: mine ? _alvin : _tika,
      sentAt: DateTime.parse('2025-11-08T$time:00+07:00'),
      content: text,
      isMine: mine,
      status: mine ? 'sent' : null,
    );

TikumChatBubble _bubble(WidgetTester tester, String text) =>
    tester.widget<TikumChatBubble>(
      find.ancestor(
        of: find.text(text),
        matching: find.byType(TikumChatBubble),
      ),
    );

Rect _rect(WidgetTester tester, String text) => tester.getRect(
  find.ancestor(of: find.text(text), matching: find.byType(TikumChatBubble)),
);

void main() {
  group('runs', () {
    final messages = [
      _at('r1', '09:00', 'One'),
      _at('r2', '09:01', 'Two'),
      _at('r3', '09:05', 'Three'),
      _at('r4', '09:06', 'Mine one', mine: true),
      _at('r5', '09:07', 'Mine two', mine: true),
    ];

    testWidgets('one sender within 3 minutes is a run: 2 px apart, 10 px '
        'between runs', (tester) async {
      await _pumpChat(tester, 'c-dm-tika', messages: messages);

      expect(_bubble(tester, 'One').first, isTrue);
      expect(_bubble(tester, 'One').last, isFalse);
      expect(_bubble(tester, 'Two').first, isFalse);
      expect(_bubble(tester, 'Two').last, isTrue);
      // Four minutes later: a run of its own.
      expect(_bubble(tester, 'Three').first, isTrue);
      expect(_bubble(tester, 'Three').last, isTrue);
      expect(_bubble(tester, 'Mine one').first, isTrue);
      expect(_bubble(tester, 'Mine two').first, isFalse);

      expect(_rect(tester, 'Two').top - _rect(tester, 'One').bottom, 2);
      expect(_rect(tester, 'Three').top - _rect(tester, 'Two').bottom, 10);
      final mineOne = _rect(tester, 'Mine one');
      expect(mineOne.top - _rect(tester, 'Three').bottom, 10);
      expect(_rect(tester, 'Mine two').top - mineOne.bottom, 2);
    });
  });

  group('unread divider', () {
    testWidgets('marks the first message since my last read and stays after '
        'the chat is read', (tester) async {
      // Tika's question came after my last read (8 Nov 09:45).
      await _pumpChat(tester, 'c-dm-tika');

      final divider = find.text('1 unread message');
      expect(divider, findsOneWidget);
      final question = find.text('Coming to the Morning Run on Sunday?');
      expect(
        tester.getRect(divider).bottom,
        lessThanOrEqualTo(tester.getRect(question).top),
      );
      final mine = find.text('Glad you came! See you next time.');
      expect(
        tester.getRect(divider).top,
        greaterThan(tester.getRect(mine).bottom),
      );
      // Full width of the list.
      expect(
        tester.getSize(find.byType(TikumUnreadDivider)).width,
        tester.getSize(find.byType(ListView)).width,
      );
    });

    testWidgets('opens the list with the divider in view', (tester) async {
      // Board Game Night: Raka, Lina and Nadia wrote after my last read.
      await _pumpChat(tester, 'c-s1');

      final divider = find.byType(TikumUnreadDivider);
      expect(find.text('3 unread messages'), findsOneWidget);
      final list = tester.getRect(find.byType(ListView));
      final rect = tester.getRect(divider);
      expect(rect.top, greaterThanOrEqualTo(list.top));
      expect(rect.bottom, lessThanOrEqualTo(list.bottom));
    });

    testWidgets('counts every message from others when I never read the '
        'chat', (tester) async {
      // Sunmori Crew with my last_read_at null: 5 text messages from others
      // and Bima's system line, which doesn't count.
      final json = asJson(await fileBackedApi().get('/chats/c-sunmori'));
      final room = ChatRoom.fromJson({
        ...json,
        'members': [
          for (final m in asJsonList(json['members']))
            asJson(m['user'])['id'] == 'u-alvin'
                ? {...m, 'last_read_at': null}
                : m,
        ],
      }, meId: 'u-alvin');
      await _pumpChat(tester, 'c-sunmori', room: room);
      expect(find.text('5 unread messages'), findsOneWidget);
      expect(
        tester.getRect(find.byType(TikumUnreadDivider)).bottom,
        lessThanOrEqualTo(
          tester.getRect(find.textContaining('Made a group')).top,
        ),
      );
    });

    testWidgets('shows again for what arrived while the chat was closed', (
      tester,
    ) async {
      const tika = ProfileSummary(id: 'u-tika', name: 'Tika', username: 'tika');
      ChatMessage fromTika(String id, DateTime sentAt, String text) =>
          ChatMessage(
            id: id,
            chatRoomId: 'c-dm-tika',
            sender: tika,
            sentAt: sentAt,
            content: text,
          );
      // After my last read (8 Nov 09:45).
      final messages = [
        fromTika('m-1', DateTime.parse('2025-11-10T09:00:00+07:00'), 'First'),
      ];
      final backend = fileBackedBackend();
      final transport = _HeldRoom(backend);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => Scaffold(
              body: TextButton(
                onPressed: () => context.push('/chat/c-dm-tika'),
                child: const Text('Open'),
              ),
            ),
          ),
          GoRoute(
            path: '/chat/:id',
            builder: (context, state) =>
                ChatScreen(chatId: state.pathParameters['id']!),
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          retry: tikumRetry,
          overrides: [
            apiProvider.overrideWithValue(
              TikumApi(backend: backend, live: transport),
            ),
            chatMessagesProvider('c-dm-tika')
                .overrideWithBuild((ref, _) async => List.of(messages)),
          ],
          child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('1 unread message'), findsOneWidget);

      // Back to the list; Tika writes after the chat was marked read.
      router.pop();
      await tester.pumpAndSettle();
      messages.add(
        fromTika('m-2', tikumNow().add(const Duration(hours: 1)), 'Second'),
      );

      // The divider waits for the room: the kept one has my last read from
      // before the first visit, which would count both messages.
      final room = transport.holdRoom = Completer<void>();
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsOneWidget);
      expect(find.byType(TikumUnreadDivider), findsNothing);
      room.complete();
      await tester.pumpAndSettle();
      expect(find.text('1 unread message'), findsOneWidget);
      final divider = tester.getRect(find.byType(TikumUnreadDivider));
      expect(
        divider.top,
        greaterThan(tester.getRect(find.text('First')).bottom),
      );
      expect(
        divider.bottom,
        lessThanOrEqualTo(tester.getRect(find.text('Second')).top),
      );
    });
  });

  group('bubble', () {
    testWidgets('without animations the ring of a jumped-to message stays for '
        'as long as it is highlighted', (tester) async {
      Future<void> pump({required bool highlighted}) => tester.pumpWidget(
        MaterialApp(
          theme: tikumTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: TikumChatBubble(
            isMe: false,
            text: 'Here',
            time: '19:02',
            highlighted: highlighted,
          ),
        ),
      );
      Iterable<BoxShadow> ring() => tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .map((b) => b.decoration)
          .whereType<ShapeDecoration>()
          .expand((d) => d.shadows ?? const <BoxShadow>[]);

      await pump(highlighted: false);
      expect(ring(), isEmpty);
      await pump(highlighted: true);
      await tester.pump(const Duration(milliseconds: 1000));
      expect(ring(), isNotEmpty);
      await pump(highlighted: false);
      expect(ring(), isEmpty);
    });

    test('one to three emoji alone are jumbo', () {
      expect(isJumboEmoji('👍'), isTrue);
      expect(isJumboEmoji('❤️'), isTrue);
      expect(isJumboEmoji('😂 😂 😂'), isTrue);
      expect(isJumboEmoji('👍🏽'), isTrue);
      expect(isJumboEmoji('👨‍👩‍👧'), isTrue);
      expect(isJumboEmoji('👍👍👍👍'), isFalse);
      expect(isJumboEmoji('ok 👍'), isFalse);
      expect(isJumboEmoji('1'), isFalse);
      expect(isJumboEmoji(''), isFalse);
    });

    testWidgets('reactions are one chip over the bubble edge with the total', (
      tester,
    ) async {
      await _pumpBubble(
        tester,
        const TikumChatBubble(
          isMe: false,
          text: 'Sunday?',
          time: '10:00',
          reactions: [TikumReactionCount('👍', 2), TikumReactionCount('❤️', 1)],
        ),
      );

      final chip = find.byType(TikumReactionChip);
      expect(chip, findsOneWidget);
      expect(find.descendant(of: chip, matching: find.text('3')), findsOne);
      final body = tester.getRect(
        find.byWidgetPredicate(
          (w) => w is Material && w.shape is TikumBubbleShape,
        ),
      );
      final row = tester.getRect(find.byType(TikumChatBubble));
      // The row keeps 17 px under the bubble for the chip.
      expect(row.bottom - body.bottom, 17);
      expect(tester.getSize(chip).height, 48);
      expect(tester.getRect(chip).bottom, row.bottom);
    });
  });
}
