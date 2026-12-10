import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/tikum_api.dart';
import 'package:tikum/core/models/models.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/labels.dart';
import 'package:tikum/features/chats/chat_screen.dart';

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
  of: find.byType(TikumReactionPicker),
  matching: find.text(emoji),
);

Finder get _pills => find.byType(TikumReactionPills);

const _tikaAsks = 'Coming to the Morning Run on Sunday?';
const _mine = 'Glad you came! See you next time.';

void main() {
  testWidgets('swiping a message right quotes it; the reply carries the '
      'quote', (tester) async {
    final api = await _pumpChat(tester, 'c-dm-tika');

    await tester.drag(find.text(_tikaAsks), const Offset(90, 0));
    await tester.pumpAndSettle();
    expect(find.text('Replying to Tika'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Yes, see you there!');
    await tester.pump();
    await tester.tap(_sendButton);
    await tester.pumpAndSettle();

    expect(find.text('Replying to Tika'), findsNothing);
    // The message, and its quote in the reply.
    expect(find.text(_tikaAsks), findsNWidgets(2));
    final page = asJson(await api.get('/chats/c-dm-tika/messages'));
    final reply = asJsonList(
      page['items'],
    ).firstWhere((m) => m['content'] == 'Yes, see you there!');
    expect(asJson(reply['reply_to'])['id'], 'm-dm-tika-3');

    // The quote scrolls to the quoted message and tints it.
    await tester.tap(find.bySemanticsLabel('Reply to Tika: $_tikaAsks'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    final tinted = tester
        .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
        .where((c) {
          final decoration = c.decoration;
          return decoration is BoxDecoration &&
              (decoration.color?.a ?? 0) > 0;
        });
    expect(tinted, hasLength(1));
    await tester.pumpAndSettle(const Duration(seconds: 2));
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
    expect(find.text('Replying to Tika'), findsOneWidget);
  });

  testWidgets('Reply in the message sheet quotes it; the close button '
      'drops it', (tester) async {
    await _pumpChat(tester, 'c-dm-tika');

    await tester.longPress(find.text(_tikaAsks));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reply'));
    await tester.pumpAndSettle();
    expect(find.text('Replying to Tika'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Cancel reply'));
    await tester.pumpAndSettle();
    expect(find.text('Replying to Tika'), findsNothing);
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
      find.descendant(of: _pills, matching: find.text('👍')),
      findsOneWidget,
    );
    final page = asJson(await api.get('/chats/c-dm-tika/messages'));
    final asked = asJsonList(
      page['items'],
    ).firstWhere((m) => m['id'] == 'm-dm-tika-3');
    expect(asJsonList(asked['reactions']).single['emoji'], '👍');

    // Another emoji replaces it.
    await tester.longPress(find.text(_tikaAsks));
    await tester.pumpAndSettle();
    await tester.tap(_inPicker('❤️'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: _pills, matching: find.text('❤️')),
      findsOneWidget,
    );
    expect(find.descendant(of: _pills, matching: find.text('👍')), findsNothing);

    // The pills list who reacted; my row removes mine.
    await tester.tap(_pills);
    await tester.pumpAndSettle();
    expect(find.text('Reactions'), findsOneWidget);
    expect(find.text('Tap to remove'), findsOneWidget);
    await tester.tap(find.text('Tap to remove'));
    await tester.pumpAndSettle();
    expect(_pills, findsNothing);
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

  testWidgets("a group member's avatar offers their profile", (tester) async {
    await _pumpChat(tester, 'c-sunmori');

    await tester.tap(find.bySemanticsLabel("Bima's profile").last);
    await tester.pumpAndSettle();
    expect(find.text('View profile'), findsOneWidget);
    expect(find.text('Send message'), findsOneWidget);

    await tester.tap(find.text('View profile'));
    await tester.pumpAndSettle();
    expect(find.text('User page u-bima'), findsOneWidget);
  });

  testWidgets('in a direct chat the avatar and the header open the profile', (
    tester,
  ) async {
    await _pumpChat(tester, 'c-dm-tika');

    await tester.tap(find.bySemanticsLabel("Tika's profile").first);
    await tester.pumpAndSettle();
    expect(find.text('User page u-tika'), findsOneWidget);

    await _pumpChat(tester, 'c-dm-tika');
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

  testWidgets('my messages in a group say how many read them; Message info '
      'names them', (tester) async {
    await _pumpChat(tester, 'c-sunmori');
    const puncak = "Let's do Puncak, the weather looks good.";

    // m-sunmori-7: Bima and Sari have read up to it.
    expect(find.text('✓✓ Read by 2'), findsOneWidget);

    await tester.longPress(find.text(puncak));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Message info'));
    await tester.pumpAndSettle();

    expect(find.text('Read by'), findsOneWidget);
    expect(find.text('Not read yet'), findsOneWidget);
    expect(find.textContaining('Bima'), findsWidgets);
    expect(find.textContaining('Sari'), findsWidgets);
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
