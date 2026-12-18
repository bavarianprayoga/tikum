import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/models/models.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/labels.dart';
import 'package:tikum/features/chats/chat_screen.dart';
import 'package:tikum/features/chats/message_info_screen.dart';

import 'sheet_dismissal.dart';
import 'test_app.dart';

/// Chat [chatId] on the sample data (signed in as Alvin), with stand-in
/// profile and chat pages that name their id.
Future<TikumApi> _pumpChat(WidgetTester tester, String chatId) async {
  final api = fileBackedApi();
  final router = GoRouter(
    initialLocation: '/chat/$chatId',
    routes: [
      GoRoute(
        path: '/chat/:id',
        builder: (context, state) =>
            ChatScreen(chatId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/user/:id',
        builder: (context, state) =>
            Scaffold(body: Text('User page ${state.pathParameters['id']}')),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [apiProvider.overrideWithValue(api)],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return api;
}

final _sendButton = find.byWidgetPredicate(
  (w) => w is TikumIcon && w.icon == TikumIcons.send,
);

Finder _inPicker(String emoji) => find.descendant(
  of: find.byType(TikumReactionBar),
  matching: find.text(emoji),
);

Finder get _chip => find.byType(TikumReactionChip);

/// The reply bar above the field, quoting [name] ("You" or a first name).
Finder _replyBar(String name) =>
    find.descendant(of: find.byType(TikumComposer), matching: find.text(name));

const _tikaAsks = 'Coming to the Morning Run on Sunday?';
const _mine = 'Glad you came! See you next time.';

void main() {
  testWidgets('swiping a message right quotes it; the reply carries the '
      'quote', (tester) async {
    final api = await _pumpChat(tester, 'c-dm-tika');

    await tester.drag(find.text(_tikaAsks), const Offset(90, 0));
    await tester.pumpAndSettle();
    expect(_replyBar('Tika'), findsOneWidget);
    expect(find.text('Replying to Tika'), findsNothing);

    await tester.enterText(find.byType(TextField), 'Yes, see you there!');
    await tester.pump();
    await tester.tap(_sendButton);
    await tester.pumpAndSettle();

    expect(_replyBar('Tika'), findsNothing);
    // The message, and its quote in the reply.
    expect(find.text(_tikaAsks), findsNWidgets(2));
    final page = asJson(await api.get('/chats/c-dm-tika/messages'));
    final reply = asJsonList(page['items'])
        .firstWhere((m) => m['content'] == 'Yes, see you there!');
    expect(asJson(reply['reply_to'])['id'], 'm-dm-tika-3');

    // The quote scrolls to the quoted message, whose bubble pulses.
    await tester.tap(find.bySemanticsLabel('Reply to Tika: $_tikaAsks'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    final pulsing = tester
        .widgetList<TikumChatBubble>(find.byType(TikumChatBubble))
        .where((b) => b.highlighted);
    expect(pulsing, hasLength(1));
    expect(pulsing.single.text, _tikaAsks);
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(
      tester
          .widgetList<TikumChatBubble>(find.byType(TikumChatBubble))
          .where((b) => b.highlighted),
      isEmpty,
    );
  });

  testWidgets('my own message can be swiped to reply too', (tester) async {
    await _pumpChat(tester, 'c-dm-tika');

    await tester.drag(find.text(_mine), const Offset(90, 0));
    await tester.pumpAndSettle();
    expect(_replyBar('You'), findsOneWidget);
  });

  testWidgets('a swipe whose gesture is cancelled does not reply', (
    tester,
  ) async {
    await _pumpChat(tester, 'c-dm-tika');
    final start = tester.getTopLeft(find.text(_tikaAsks)).dx;

    final gesture = await tester.startGesture(
      tester.getCenter(find.text(_tikaAsks)),
    );
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump();
    }
    // Armed: the bubble is past the 56 px trigger.
    expect(
      tester.getTopLeft(find.text(_tikaAsks)).dx - start,
      greaterThanOrEqualTo(56),
    );
    await gesture.cancel();
    await tester.pumpAndSettle();

    expect(_replyBar('Tika'), findsNothing);
    expect(tester.getTopLeft(find.text(_tikaAsks)).dx, closeTo(start, 0.5));
  });

  testWidgets('a message already shown keeps its row when another one comes '
      'in', (tester) async {
    await _pumpChat(tester, 'c-dm-tika');
    Future<void> send(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
      await tester.tap(_sendButton);
      await tester.pumpAndSettle();
    }

    // The first one's entrance, by its state.
    State<StatefulWidget> entranceOf(String text) => tester.state(
      find
          .descendant(
            of: find.ancestor(
              of: find.text(text),
              matching: find.byType(TikumMessageEntrance),
            ),
            matching: find.byType(TweenAnimationBuilder<double>),
          )
          .first,
    );

    await send('First new one');
    final first = entranceOf('First new one');
    await send('Second new one');

    // Not built again as new: same state, so no second entrance.
    expect(identical(entranceOf('First new one'), first), isTrue);
  });

  test('the swipe follows the finger, then resists past 56 px', () {
    expect(TikumSwipeToReply.follow(30), 30);
    expect(TikumSwipeToReply.follow(56), 56);
    expect(TikumSwipeToReply.follow(76), closeTo(63, 0.001));
    expect(TikumSwipeToReply.follow(400), 84);
    expect(TikumSwipeToReply.follow(-10), 0);
  });

  testWidgets('closing the keyboard lets go of the field, so a sheet '
      "doesn't bring the keyboard back", (tester) async {
    await _pumpChat(tester, 'c-dm-tika');
    await tester.drag(find.text(_tikaAsks), const Offset(90, 0));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode?.hasFocus, isTrue);

    tester.view.viewInsets = const FakeViewPadding(bottom: 800);
    await tester.pump();
    expect(field.focusNode?.hasFocus, isTrue);
    tester.view.resetViewInsets();
    await tester.pump();

    expect(field.focusNode?.hasFocus, isFalse);
    expect(_replyBar('Tika'), findsOneWidget);
  });

  testWidgets('Reply in the focus view quotes it; the close button drops it', (
    tester,
  ) async {
    await _pumpChat(tester, 'c-dm-tika');

    await tester.longPress(find.text(_tikaAsks));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reply'));
    await tester.pumpAndSettle();
    expect(_replyBar('Tika'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Replying to Tika: $_tikaAsks'),
      findsOneWidget,
    );

    await tester.tap(find.bySemanticsLabel('Cancel reply'));
    await tester.pumpAndSettle();
    expect(_replyBar('Tika'), findsNothing);
  });

  testWidgets('reaction list closes by drag and scrim', (tester) async {
    await _pumpChat(tester, 'c-dm-tika');
    await tester.longPress(find.text(_tikaAsks));
    await tester.pumpAndSettle();
    await tester.tap(_inPicker('👍'));
    await tester.pumpAndSettle();
    await checkSheetDismissal(tester, () => tester.tap(_chip));
  });

  testWidgets('holding a message reacts; picking the same emoji removes it', (
    tester,
  ) async {
    final api = await _pumpChat(tester, 'c-dm-tika');

    await tester.longPress(find.text(_tikaAsks));
    await tester.pumpAndSettle();
    await tester.tap(_inPicker('👍'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: _chip, matching: find.text('👍')),
      findsOneWidget,
    );
    // One chip with a 48 px tap box, over the bubble's bottom edge.
    expect(tester.getSize(_chip).height, 48);
    final page = asJson(await api.get('/chats/c-dm-tika/messages'));
    final asked = asJsonList(page['items'])
        .firstWhere((m) => m['id'] == 'm-dm-tika-3');
    expect(asJsonList(asked['reactions']).single['emoji'], '👍');

    // Another emoji replaces it.
    await tester.longPress(find.text(_tikaAsks));
    await tester.pumpAndSettle();
    await tester.tap(_inPicker('❤️'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: _chip, matching: find.text('❤️')),
      findsOneWidget,
    );
    expect(find.descendant(of: _chip, matching: find.text('👍')), findsNothing);

    // The chip lists who reacted; my row removes mine.
    await tester.tap(_chip);
    await tester.pumpAndSettle();
    expect(find.text('Reactions'), findsOneWidget);
    expect(find.text('Tap to remove'), findsOneWidget);
    await tester.tap(find.text('Tap to remove'));
    await tester.pumpAndSettle();
    expect(_chip, findsNothing);
  });

  testWidgets('Delete for me folds the message away; it stays gone', (
    tester,
  ) async {
    final api = await _pumpChat(tester, 'c-dm-tika');

    await tester.longPress(find.text(_mine));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete for me'));
    await tester.pumpAndSettle(); // the toast is in: its 4 s start now
    expect(find.text('Message deleted for you'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    expect(find.text(_mine), findsNothing);
    final page = asJson(await api.get('/chats/c-dm-tika/messages'));
    expect(
      asJsonList(page['items']).map((m) => m['id']),
      isNot(contains('m-dm-tika-2')),
    );
  });

  testWidgets('Undo keeps a message deleted for me', (tester) async {
    final api = await _pumpChat(tester, 'c-dm-tika');

    await tester.longPress(find.text(_tikaAsks));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete for me'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(find.text(_tikaAsks), findsOneWidget);
    final page = asJson(await api.get('/chats/c-dm-tika/messages'));
    expect(asJsonList(page['items']), hasLength(3));
  });

  testWidgets('member actions close by drag and scrim', (tester) async {
    await _pumpChat(tester, 'c-sunmori');
    await checkSheetDismissal(
      tester,
      () => tester.tap(find.bySemanticsLabel("Bima's profile").last),
    );
  });

  testWidgets("a group member's avatar offers their profile", (tester) async {
    await _pumpChat(tester, 'c-sunmori');

    // Names sit inside the run's first bubble, in the sender's colour.
    final named = tester
        .widgetList<TikumChatBubble>(find.byType(TikumChatBubble))
        .where((b) => b.senderName == 'Bima');
    expect(named, isNotEmpty);
    expect(named.every((b) => b.first && b.showAvatar), isTrue);

    await tester.tap(find.bySemanticsLabel("Bima's profile").last);
    await tester.pumpAndSettle();
    expect(find.text('View profile'), findsOneWidget);
    expect(find.text('Send message'), findsOneWidget);

    await tester.tap(find.text('View profile'));
    await tester.pumpAndSettle();
    expect(find.text('User page u-bima'), findsOneWidget);
  });

  testWidgets('a direct chat has no avatars by the bubbles; the header opens '
      'the profile', (tester) async {
    await _pumpChat(tester, 'c-dm-tika');

    expect(find.bySemanticsLabel("Tika's profile"), findsNothing);
    expect(
      find.descendant(
        of: find.byType(TikumChatBubble),
        matching: find.byType(TikumAvatar),
      ),
      findsNothing,
    );

    await tester.tap(
      find.descendant(
        of: find.byType(TikumChatHeader),
        matching: find.byType(TikumAvatar),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('User page u-tika'), findsOneWidget);
  });

  testWidgets('the group header lists the members', (tester) async {
    await _pumpChat(tester, 'c-sunmori');

    await tester.tap(find.text('Sunmori Crew'));
    await tester.pumpAndSettle();
    expect(find.text('Members'), findsOneWidget);
    expect(find.text('6 people'), findsOneWidget);
    expect(find.text('You'), findsOneWidget);
  });

  testWidgets("my messages in a group say how many read them; Message info "
      "lists who has and who hasn't", (tester) async {
    await _pumpChat(tester, 'c-sunmori');
    const puncak = "Let's do Puncak, the weather looks good.";

    // It opens at the unread divider; scroll until the message shows.
    await tester.dragUntilVisible(
      find.text(puncak),
      find.byType(ListView),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();

    // m-sunmori-7: Bima and Sari have read up to it; the message says so.
    expect(find.bySemanticsLabel(RegExp(r', Read by 2$')), findsOneWidget);
    expect(find.text('✓✓ Read by 2'), findsNothing);
    // Not everyone has: a plain ✓, not the gold ✓✓.
    final tick = tester.widget<TikumIcon>(
      find.descendant(
        of: find.widgetWithText(TikumChatBubble, puncak),
        matching: find.byWidgetPredicate(
          (w) =>
              w is TikumIcon &&
              (w.icon == TikumIcons.check || w.icon == TikumIcons.checkDouble),
        ),
      ),
    );
    expect(tick.icon, TikumIcons.check);
    expect(tick.color, isNot(TikumPalette.dark.readTickOnAccent));

    await tester.longPress(find.text(puncak));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Message info'));
    await tester.pumpAndSettle();

    final page = find.byType(MessageInfoScreen);
    expect(page, findsOneWidget);
    Finder onPage(Finder f) => find.descendant(of: page, matching: f);
    // The message itself on top, then Read by, Not read yet and Sent.
    expect(
      onPage(find.widgetWithText(TikumChatBubble, puncak)),
      findsOneWidget,
    );
    expect(onPage(find.text('Read by')), findsOneWidget);
    expect(onPage(find.text('Not read yet')), findsOneWidget);
    expect(onPage(find.text('Sent')), findsOneWidget);
    final readBy = tester.getTopLeft(onPage(find.text('Read by'))).dy;
    final notYet = tester.getTopLeft(onPage(find.text('Not read yet'))).dy;
    for (final name in ['Bima', 'Sari']) {
      final y = tester.getTopLeft(onPage(find.textContaining(name)).first).dy;
      expect(y, greaterThan(readBy));
      expect(y, lessThan(notYet));
    }
    expect(
      tester.getTopLeft(onPage(find.text('Sent'))).dy,
      greaterThan(notYet),
    );
  });

  test('a group message is read once every other member has read it', () async {
    final room = asJson(await fileBackedApi().get('/chats/c-sunmori'));
    // Everyone else has read up to Sunday's plan (m-sunmori-7), but Dimas
    // only when [dimasRead].
    Future<ChatMessage> plan({required bool dimasRead}) async {
      final members = [
        for (final m in asJsonList(room['members']))
          {
            ...m,
            if (asJson(m['user'])['id'] != 'u-alvin')
              'last_read_at': !dimasRead && asJson(m['user'])['id'] == 'u-dimas'
                  ? null
                  : '2025-11-14T12:00:00+07:00',
          },
      ];
      final container = ProviderContainer(
        overrides: [
          chatProvider('c-sunmori').overrideWithBuild(
            (ref, _) => ChatRoom.fromJson({
              ...room,
              'members': members,
            }, meId: 'u-alvin'),
          ),
        ],
      );
      addTearDown(container.dispose);
      final messages = await container.read(
        chatMessagesProvider('c-sunmori').future,
      );
      return messages.firstWhere((m) => m.id == 'm-sunmori-7');
    }

    final waiting = await plan(dimasRead: false);
    expect(waiting.status, 'sent');
    expect(waiting.readers, 4);
    final read = await plan(dimasRead: true);
    expect(read.status, 'read');
    expect(read.readers, 5);
  });

  test('the sample backend quotes replies and groups reactions', () async {
    final api = fileBackedApi();
    await api.put(
      '/chats/c-sunmori/messages/m-sunmori-8/reaction',
      body: {'emoji': '🙏'},
    );
    final sent = ChatMessage.fromJson(
      asJson(
        await api.post(
          '/chats/c-sunmori/messages',
          body: {
            'id': '00000000-0000-4000-8000-000000000001',
            'content': 'Works for me',
            'reply_to_id': 'm-sunmori-8',
          },
        ),
      ),
      meId: 'u-alvin',
    );
    expect(sent.replyTo?.id, 'm-sunmori-8');
    expect(sent.replyTo?.text, 'Sunday 06:00 at BSD?');

    final page = asJson(await api.get('/chats/c-sunmori/messages'));
    final asked = ChatMessage.fromJson(
      asJsonList(page['items']).firstWhere((m) => m['id'] == 'm-sunmori-8'),
      meId: 'u-alvin',
    );
    expect(asked.reactionOf('u-alvin'), '🙏');
    expect(asked.reactions.single.users.single.id, 'u-alvin');

    // A system message can't be quoted or reacted to.
    await expectLater(
      api.post(
        '/chats/c-sunmori/messages',
        body: {
          'id': '00000000-0000-4000-8000-000000000002',
          'content': 'Hi',
          'reply_to_id': 'm-sunmori-6',
        },
      ),
      throwsA(isA<TikumApiException>()),
    );
    await expectLater(
      api.put(
        '/chats/c-sunmori/messages/m-sunmori-6/reaction',
        body: {'emoji': '👍'},
      ),
      throwsA(isA<TikumApiException>()),
    );
  });
}
