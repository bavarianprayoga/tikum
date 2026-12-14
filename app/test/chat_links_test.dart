import 'dart:async';
import 'dart:ui' as ui show BoxHeightStyle;

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/models/models.dart' show Session;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/skeleton.dart';
import 'package:tikum/core/widgets/ticket.dart';
import 'package:tikum/features/chats/chat_screen.dart';
import 'package:tikum/features/chats/session_link_preview.dart';
import 'package:tikum/features/discover/browse_session_card.dart';

import 'test_app.dart';

/// The chat with Tika, and a stand-in session page that names its id.
Future<void> _pumpChat(WidgetTester tester) async {
  final router = GoRouter(
    initialLocation: '/chat/c-dm-tika',
    routes: [
      GoRoute(
        path: '/chat/:id',
        builder: (context, state) =>
            ChatScreen(chatId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/session/:id',
        builder: (context, state) =>
            Scaffold(body: Text('Session page ${state.pathParameters['id']}')),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [apiProvider.overrideWithValue(fileBackedApi())],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _send(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(
    find.byWidgetPredicate((w) => w is TikumIcon && w.icon == TikumIcons.send),
  );
  await tester.pumpAndSettle();
}

const _invite = 'https://tikum.app/s/s11';

void main() {
  testWidgets('an invite link shows a ticket stub in the bubble; tapping it '
      'opens the session', (tester) async {
    await _pumpChat(tester);
    await _send(tester, 'Come play $_invite tonight');

    final stub = find.byType(SessionLinkPreview);
    expect(stub, findsOneWidget);
    expect(find.byType(BrowseSessionCard), findsNothing);
    // Inside the bubble, above the text.
    expect(
      find.ancestor(of: stub, matching: find.byType(TikumChatBubble)),
      findsOneWidget,
    );
    final link = find.textContaining(_invite, findRichText: true);
    expect(tester.getBottomLeft(stub).dy, lessThan(tester.getTopLeft(link).dy));
    expect(
      find.descendant(of: stub, matching: find.text('Badminton Doubles')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: stub, matching: find.text('8 of 10 going')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: stub, matching: find.byType(TikumPerforation)),
      findsOneWidget,
    );
    // The loading stub is as tall as the stub, so nothing jumps.
    expect(tester.getSize(stub).height, SessionLinkPreview.loadingHeight);
    expect(
      tester.getSize(stub).width,
      greaterThanOrEqualTo(SessionLinkPreview.width),
    );

    await tester.tap(
      find.descendant(of: stub, matching: find.text('Badminton Doubles')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Session page s11'), findsOneWidget);
  });

  testWidgets("the stub shows a session's reserved spots apart from the "
      'people going', (tester) async {
    await _pumpChat(tester);
    // Coffee Cupping: 1 of its 6 spots is reserved.
    await _send(tester, 'Join us https://tikum.app/s/s19');

    expect(
      find.descendant(
        of: find.byType(SessionLinkPreview),
        matching: find.textContaining(RegExp(r'^\d of 6 going · 1 reserved$')),
      ),
      findsOneWidget,
    );
  });

  testWidgets('tapping the invite link in the text opens the session here', (
    tester,
  ) async {
    final launcher = installFakeLauncher();
    await _pumpChat(tester);
    await _send(tester, 'Come play $_invite tonight');

    await tester.tapOnText(find.textRange.ofSubstring(_invite));
    await tester.pumpAndSettle();

    expect(find.text('Session page s11'), findsOneWidget);
    expect(launcher.launched, isEmpty);
  });

  testWidgets('a tap between two lines of a link still opens it', (
    tester,
  ) async {
    await _pumpChat(tester);
    const long = '$_invite?from=chat&note=a-long-address-that-wraps';
    await _send(tester, 'See $long');

    final text = find.textContaining(long, findRichText: true);
    final paragraph = tester.renderObject<RenderParagraph>(text);
    final start = 'See '.length;
    final selection = TextSelection(
      baseOffset: start,
      extentOffset: start + long.length,
    );
    final lines = paragraph.getBoxesForSelection(
      selection,
      boxHeightStyle: ui.BoxHeightStyle.includeLineSpacingMiddle,
    );
    expect(lines.length, greaterThan(1), reason: 'the address wraps');
    // Just above the second line's glyphs: in no glyph's bounds.
    final glyphs = paragraph.getBoxesForSelection(selection)[1].toRect();
    final gap = Offset(glyphs.center.dx, (lines[1].top + glyphs.top) / 2);
    expect(glyphs.contains(gap), isFalse);
    expect(lines[1].toRect().contains(gap), isTrue);

    await tester.tapAt(paragraph.localToGlobal(gap));
    await tester.pumpAndSettle();

    expect(find.text('Session page s11'), findsOneWidget);
  });

  testWidgets('another address opens outside the app and has no card', (
    tester,
  ) async {
    final launcher = installFakeLauncher();
    await _pumpChat(tester);
    await _send(tester, 'Menu: www.kopi.id/menu.');

    expect(find.byType(SessionLinkPreview), findsNothing);
    await tester.tapOnText(find.textRange.ofSubstring('www.kopi.id/menu'));
    await tester.pumpAndSettle();

    expect(launcher.launched, ['https://www.kopi.id/menu']);
  });

  testWidgets("an address that won't open says so", (tester) async {
    final launcher = installFakeLauncher()..failWith = Exception('no app');
    await _pumpChat(tester);
    await _send(tester, 'https://example.com');

    await tester.tapOnText(find.textRange.ofSubstring('https://example.com'));
    await tester.pumpAndSettle();

    expect(launcher.launched, isEmpty);
    expect(find.text("Couldn't open the link"), findsOneWidget);
  });

  testWidgets('a shimmering stub stands in while the session loads', (
    tester,
  ) async {
    final loading = Completer<Session>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWithBuild((ref, _) => loading.future),
        ],
        child: MaterialApp(
          theme: tikumTheme(),
          home: const Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SessionLinkPreview('s11'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.bySemanticsLabel('Loading session'), findsOneWidget);
    expect(
      tester.getSize(find.byType(TikumSkeletonBox)),
      const Size(SessionLinkPreview.width, SessionLinkPreview.loadingHeight),
    );
  });

  testWidgets("a link to a session that can't be loaded shows no card", (
    tester,
  ) async {
    await _pumpChat(tester);
    await _send(tester, 'https://tikum.app/s/no-such-session');

    expect(find.byType(BrowseSessionCard), findsNothing);
    expect(find.bySemanticsLabel('Loading session'), findsNothing);
    expect(find.text('https://tikum.app/s/no-such-session'), findsOneWidget);
  });

  testWidgets('a long press on a link still opens the message actions', (
    tester,
  ) async {
    await _pumpChat(tester);
    await _send(tester, 'Come play $_invite tonight');

    await tester.longPress(find.textContaining(_invite, findRichText: true));
    await tester.pumpAndSettle();

    expect(find.text('Copy text'), findsOneWidget);
    expect(find.text('Session page s11'), findsNothing);
  });
}
