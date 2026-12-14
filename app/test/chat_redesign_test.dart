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
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/labels.dart';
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

/// Answers from the sample backend; while [holdRead] is set, POST
/// /chats/{id}/read waits for it, as on a slow network.
class _HeldRead implements ApiTransport {
  _HeldRead(this._backend);

  final SampleBackend _backend;
  Completer<void>? holdRead;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'POST' && path.endsWith('/read')) await holdRead?.future;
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

/// The bubble outline drawn for the message showing [text].
TikumBubbleShape _shape(WidgetTester tester, String text) =>
    tester
            .widgetList<Material>(
              find.ancestor(
                of: find.text(text),
                matching: find.byType(Material),
              ),
            )
            .firstWhere((m) => m.shape is TikumBubbleShape)
            .shape!
        as TikumBubbleShape;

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

    testWidgets("only a run's first bubble has the tail; joined corners "
        'are 6', (tester) async {
      await _pumpChat(tester, 'c-dm-tika', messages: messages);

      final one = _shape(tester, 'One');
      expect(one.tail, isTrue);
      expect(one.isMe, isFalse);
      expect(one.joinedBottom, isTrue);
      final two = _shape(tester, 'Two');
      expect(two.tail, isFalse);
      expect(two.joinedTop, isTrue);
      expect(two.joinedBottom, isFalse);
      expect(_shape(tester, 'Mine one').isMe, isTrue);
      expect(_shape(tester, 'Mine one').tail, isTrue);

      // The tail sticks out on the sender's side at the top.
      const rect = Rect.fromLTWH(0, 0, 100, 40);
      final path = one.getOuterPath(rect);
      expect(path.contains(const Offset(-5, 1)), isTrue);
      expect(path.contains(const Offset(105, 1)), isFalse);
      final mine = _shape(tester, 'Mine one').getOuterPath(rect);
      expect(mine.contains(const Offset(105, 1)), isTrue);
    });

    testWidgets('a direct chat has no avatars; the time sits inside the '
        'bubble', (tester) async {
      await _pumpChat(tester, 'c-dm-tika', messages: messages);

      expect(
        find.descendant(
          of: find.byType(TikumChatBubble),
          matching: find.byType(TikumAvatar),
        ),
        findsNothing,
      );
      final body = tester.getRect(
        find
            .ancestor(of: find.text('One'), matching: find.byType(Material))
            .first,
      );
      final time = tester.getRect(find.text('09:00'));
      expect(body.contains(time.topLeft), isTrue);
      expect(body.contains(time.bottomRight), isTrue);
      // A short text: the time is on the same line, after it.
      expect(time.left, greaterThan(tester.getRect(find.text('One')).right));
      expect(time.bottom, closeTo(tester.getRect(find.text('One')).bottom, 4));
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

    testWidgets('none when everything was read', (tester) async {
      await _pumpChat(tester, 'c-s11');
      expect(find.byType(TikumUnreadDivider), findsNothing);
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
      final transport = _HeldRead(backend);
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

      // The chat shows what it had until marking it read reloads it.
      final read = transport.holdRead = Completer<void>();
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsNothing);
      read.complete();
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

    testWidgets('jumbo emoji show at 40 px without a bubble', (tester) async {
      await _pumpBubble(
        tester,
        const TikumChatBubble(isMe: false, text: '👍', time: '10:00'),
      );

      expect(tester.widget<Text>(find.text('👍')).style?.fontSize, 40);
      expect(
        find.byWidgetPredicate(
          (w) => w is Material && w.shape is TikumBubbleShape,
        ),
        findsNothing,
      );
      expect(find.text('10:00'), findsOneWidget);
    });

    testWidgets('an emoji with other text stays in a bubble', (tester) async {
      await _pumpBubble(
        tester,
        const TikumChatBubble(isMe: false, text: 'Nice 👍', time: '10:00'),
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is Material && w.shape is TikumBubbleShape,
        ),
        findsOneWidget,
      );
    });

    testWidgets('my read message shows ✓✓ in the read colour', (tester) async {
      await _pumpBubble(
        tester,
        const TikumChatBubble(
          isMe: true,
          text: 'See you',
          time: '10:00',
          status: TikumMessageStatus.read,
        ),
      );

      final tick = tester.widget<TikumIcon>(
        find.byWidgetPredicate(
          (w) => w is TikumIcon && w.icon == TikumIcons.checkDouble,
        ),
      );
      expect(tick.color, TikumPalette.dark.readTickOnAccent);
      expect(tick.size, 16);
      expect(find.bySemanticsLabel('Read'), findsOneWidget);
      expect(find.text('✓✓ Read'), findsNothing);
      // My bubble is the accent.
      final body = tester.widget<Material>(
        find.byWidgetPredicate(
          (w) => w is Material && w.shape is TikumBubbleShape,
        ),
      );
      expect(body.color, TikumPalette.dark.accent);
    });

    testWidgets('a group run shows the name and avatar on its first bubble '
        'only', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: tikumTheme(),
          home: const Scaffold(
            body: Column(
              children: [
                TikumChatBubble(
                  isMe: false,
                  showAvatar: true,
                  senderName: 'Bima',
                  senderColor: TikumColors.violet,
                  initials: 'BM',
                  text: 'First',
                  time: '10:00',
                  last: false,
                ),
                TikumChatBubble(
                  isMe: false,
                  showAvatar: true,
                  initials: 'BM',
                  text: 'Second',
                  time: '10:01',
                  first: false,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(TikumAvatar), findsOneWidget);
      expect(tester.getSize(find.byType(TikumAvatar)), const Size(28, 28));
      final name = tester.widget<Text>(find.text('Bima'));
      expect(name.style?.fontSize, 12.5);
      expect(name.style?.fontWeight, FontWeight.w600);
      // The later bubble keeps the 36 px indent.
      expect(
        tester.getTopLeft(find.text('Second')).dx -
            tester.getTopLeft(find.byType(TikumChatBubble).last).dx,
        greaterThanOrEqualTo(36),
      );
    });

    testWidgets('a quote is a tinted block without a side bar', (tester) async {
      await _pumpBubble(
        tester,
        const TikumChatBubble(
          isMe: false,
          text: 'Sure',
          time: '10:00',
          quote: TikumQuote(name: 'You', text: 'Bring the rackets?'),
        ),
      );

      final quote = find.bySemanticsLabel('Reply to You: Bring the rackets?');
      expect(quote, findsOneWidget);
      final boxes = tester.widgetList<DecoratedBox>(
        find.descendant(of: quote, matching: find.byType(DecoratedBox)),
      );
      final box = boxes.first.decoration as BoxDecoration;
      expect(box.border, isNull);
      expect(box.borderRadius, const BorderRadius.all(Radius.circular(11)));
      final name = tester.widget<Text>(find.text('You'));
      expect(name.style?.color, TikumPalette.dark.accent);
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

  group('composer', () {
    Future<(TextEditingController, List<String>)> pumpComposer(
      WidgetTester tester, {
      bool reduced = false,
    }) async {
      final taps = <String>[];
      final text = TextEditingController();
      addTearDown(text.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: tikumTheme(),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
              child: Scaffold(
                body: Column(
                  children: [
                    const Expanded(child: SizedBox()),
                    TikumComposer(
                      controller: text,
                      onSend: () => taps.add('send'),
                      onCamera: () => taps.add('camera'),
                      onAttach: () => taps.add('attach'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      return (text, taps);
    }

    testWidgets('the round button is the camera until there is text, then '
        'Send', (tester) async {
      final (_, taps) = await pumpComposer(tester);

      expect(find.bySemanticsLabel('Camera'), findsOneWidget);
      expect(find.bySemanticsLabel('Send'), findsNothing);
      expect(
        tester.getSize(find.bySemanticsLabel('Camera')),
        const Size(48, 48),
      );
      await tester.tap(find.bySemanticsLabel('Camera'));
      expect(taps, ['camera']);

      await tester.enterText(find.byType(TextField), 'Hi');
      await tester.pump();
      expect(find.bySemanticsLabel('Send'), findsOneWidget);
      expect(find.bySemanticsLabel('Camera'), findsNothing);
      // The camera turns out, Send turns in.
      final turns = {
        for (final r in tester.widgetList<AnimatedRotation>(
          find.byType(AnimatedRotation),
        ))
          ((r.child! as AnimatedScale).child! as TikumIcon).icon: r.turns,
      };
      expect(turns, {TikumIcons.camera: -0.25, TikumIcons.send: 0.0});
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Send'));
      expect(taps, ['camera', 'send']);
    });

    testWidgets('attach sits inside the pill field, 48 px', (tester) async {
      final (_, taps) = await pumpComposer(tester);

      final attach = find.bySemanticsLabel(
        'Attach photos, videos or a location',
      );
      expect(tester.getSize(attach), const Size(48, 48));
      final field = tester.getRect(find.byType(TextField));
      final button = tester.getRect(find.bySemanticsLabel('Camera'));
      expect(tester.getRect(attach).left, greaterThanOrEqualTo(field.right));
      expect(tester.getRect(attach).right, lessThan(button.left));
      expect(field.height, greaterThanOrEqualTo(48));
      await tester.tap(attach);
      expect(taps, ['attach']);
    });

    testWidgets('reduced motion: the icons only crossfade', (tester) async {
      await pumpComposer(tester, reduced: true);
      await tester.enterText(find.byType(TextField), 'Hi');
      await tester.pump();
      for (final r in tester.widgetList<AnimatedRotation>(
        find.byType(AnimatedRotation),
      )) {
        expect(r.duration, Duration.zero);
      }
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.bySemanticsLabel('Send'), findsOneWidget);
    });

    testWidgets('the reply bar names who is quoted, without "Replying to"', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: tikumTheme(),
          home: const Scaffold(
            body: Column(
              children: [
                Expanded(child: SizedBox()),
                TikumComposer(
                  replyTo: TikumQuote(name: 'Nadia', text: 'See you at 7!'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Nadia'), findsOneWidget);
      expect(find.textContaining('Replying to'), findsNothing);
      expect(
        tester.getSize(find.bySemanticsLabel('Cancel reply')),
        const Size(48, 48),
      );
    });
  });
}
