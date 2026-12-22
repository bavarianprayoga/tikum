import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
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
