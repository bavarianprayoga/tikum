import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/motion.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/features/chats/media_viewer_screen.dart';

import '../test_app.dart';

// m-s1-5 in Board Game Night has one photo (a-s1-5-1).
const _chatId = 'c-s1';
const _messageId = 'm-s1-5';
const _photo = 'assets/images/sessions/board-game-night.jpg';

Finder _hero(String tag) =>
    find.byWidgetPredicate((w) => w is Hero && w.tag == tag);

/// A chat with one photo bubble that opens the viewer on the real page.
Future<void> _pumpChat(WidgetTester tester, {bool reduced = false}) async {
  final router = GoRouter(
    initialLocation: '/chat',
    routes: [
      GoRoute(
        path: '/chat',
        builder: (context, state) => Scaffold(
          body: Center(
            child: TikumChatBubble(
              isMe: false,
              time: '14:02',
              media: const [TikumMediaItem(imagePath: _photo)],
              mediaHeroId: _messageId,
              onMediaTap: (i) => context.push('/media'),
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/media',
        pageBuilder: (context, state) => mediaViewerPage(
          context,
          key: state.pageKey,
          child: const MediaViewerScreen(
            chatId: _chatId,
            messageId: _messageId,
          ),
        ),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiProvider.overrideWithValue(fileBackedApi())],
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
}

ModalRoute<Object?> _viewerRoute(WidgetTester tester) => ModalRoute.of(
  tester.element(find.byType(MediaViewerScreen, skipOffstage: false)),
)!;

bool _heroEnabled(WidgetTester tester, Finder hero) => tester
    .widget<HeroMode>(
      find
          .ancestor(
            of: hero,
            matching: find.byType(HeroMode, skipOffstage: false),
          )
          .first,
    )
    .enabled;

void main() {
  group('Photo to viewer Hero', () {
    testWidgets('thumb and viewer share a Hero tag', (tester) async {
      final tag = chatMediaHeroTag(_messageId, 0);
      expect(tag, 'chat-media-$_messageId-0');

      await _pumpChat(tester);
      expect(_hero(tag), findsOneWidget);
      expect(_heroEnabled(tester, _hero(tag)), isTrue);

      await tester.tap(find.bySemanticsLabel(RegExp(r'^Photo 1\b')));
      await tester.pump();
      // Part-way through the push the viewer is fading in.
      await tester.pump(const Duration(milliseconds: 100));
      final value = _viewerRoute(tester).animation!.value;
      expect(value, greaterThan(0));
      expect(value, lessThan(1));

      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // The chat stays under the viewer, for a photo that is pulled away.
      expect(_hero(tag), findsNWidgets(2));
      expect(
        find.descendant(
          of: find.byType(MediaViewerScreen),
          matching: _hero(tag),
        ),
        findsOneWidget,
      );
      expect(find.semantics.byLabel('Photo 1 of 1'), findsOne);

      // And back: the photo flies home without errors.
      GoRouter.of(tester.element(find.byType(MediaViewerScreen))).pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(MediaViewerScreen), findsNothing);
      expect(_hero(tag), findsOneWidget);
    });

    testWidgets('pending bubbles and videos have no Hero', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: tikumTheme(),
          home: const Scaffold(
            body: Column(
              children: [
                TikumChatBubble(
                  isMe: true,
                  time: '14:02',
                  pending: true,
                  media: [TikumMediaItem(imagePath: _photo)],
                ),
                TikumChatBubble(
                  isMe: true,
                  time: '14:03',
                  mediaHeroId: 'm-video',
                  media: [TikumMediaItem(imagePath: _photo, isVideo: true)],
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(Hero), findsNothing);
    });

    testWidgets('route uses a fade transition', (tester) async {
      await pumpTikumApp(tester);
      GoRouter.of(tester.element(find.byType(Scaffold).first))
          .go('/chat/$_chatId/media/$_messageId/0');
      await tester.pumpAndSettle();

      final route = _viewerRoute(tester);
      expect(route.settings, isA<CustomTransitionPage<void>>());
      expect(route.transitionDuration, TikumMotion.long);
      expect(route.reverseTransitionDuration, TikumMotion.medium);
      expect(
        find.ancestor(
          of: find.byType(MediaViewerScreen),
          matching: find.byType(FadeTransition),
        ),
        findsWidgets,
      );
      expect(find.semantics.byLabel('Photo 1 of 1'), findsOne);
    });

    testWidgets('reduced motion: no flight, a 100 ms fade', (tester) async {
      final tag = chatMediaHeroTag(_messageId, 0);
      await _pumpChat(tester, reduced: true);
      expect(_heroEnabled(tester, _hero(tag)), isFalse);

      await tester.tap(find.bySemanticsLabel(RegExp(r'^Photo 1\b')));
      await tester.pump();
      final route = _viewerRoute(tester);
      expect(route.transitionDuration, const Duration(milliseconds: 100));
      expect(
        route.reverseTransitionDuration,
        const Duration(milliseconds: 100),
      );

      // The route's ticker starts on the frame after the push.
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 100));
      expect(route.animation!.status, AnimationStatus.completed);
      expect(
        _heroEnabled(
          tester,
          find.descendant(
            of: find.byType(MediaViewerScreen),
            matching: _hero(tag),
          ),
        ),
        isFalse,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
