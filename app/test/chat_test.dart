import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/features/chats/chat_screen.dart';
import 'package:tikum/features/chats/inbox_screen.dart';
import 'package:tikum/features/chats/message_requests_screen.dart';

/// Fixtures are read synchronously from disk (flutter test runs in the
/// package root), so loading completes inside the fake-async test zone.
TikumApi _testApi() => TikumApi(
  backend: SampleBackend(
    loadAsset: (key) async => File(key).readAsStringSync(),
  ),
);

/// The Inbox and the chat screen behind a small router.
Future<void> _pump(WidgetTester tester, String location) async {
  final router = GoRouter(
    initialLocation: location,
    routes: [
      GoRoute(
        path: '/inbox',
        builder: (context, state) => const Scaffold(body: InboxScreen()),
      ),
      GoRoute(
        path: '/message-requests',
        builder: (context, state) => const MessageRequestsScreen(),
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
      overrides: [apiProvider.overrideWithValue(_testApi())],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

final _sendButton = find.byWidgetPredicate(
  (w) => w is TikumIcon && w.icon == TikumIcons.send,
);

void main() {
  testWidgets('Inbox lists Board Game Night with its last message', (
    tester,
  ) async {
    await _pump(tester, '/inbox');

    expect(find.text('Board Game Night'), findsOneWidget);
    // The API's last_message has no sender name: others' previews are bare.
    expect(find.text('See you at 7!'), findsOneWidget);
  });

  testWidgets('opening Board Game Night shows its messages; Hello is sent', (
    tester,
  ) async {
    await _pump(tester, '/inbox');

    await tester.tap(find.text('Board Game Night'));
    await tester.pumpAndSettle();
    // Messages are built as they scroll in: scroll up to an older one.
    await tester.scrollUntilVisible(
      find.text('Splendor please 🙏'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Splendor please 🙏'), findsOneWidget);
    expect(find.text('Archived chat · read-only'), findsNothing);

    await tester.enterText(find.byType(TextField), 'Hello');
    await tester.pump();
    await tester.tap(_sendButton);
    await tester.pumpAndSettle();

    expect(find.text('Hello'), findsOneWidget);
    expect(find.text('✓ Sent'), findsWidgets);
  });

  testWidgets("Message requests shows Andre's request and Delete removes it", (
    tester,
  ) async {
    await _pump(tester, '/inbox');

    await tester.tap(find.text('Message requests'));
    await tester.pumpAndSettle();
    expect(find.byType(MessageRequestsScreen), findsOneWidget);
    expect(find.text('Hi! Is Board Game Night still open?'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('request-c-dm-andre')),
        matching: find.text('Delete'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Hi! Is Board Game Night still open?'), findsNothing);
    expect(find.text('Message request deleted'), findsOneWidget);
  });

  testWidgets('Friends shows friend requests and all friends', (tester) async {
    await _pump(tester, '/inbox');
    expect(find.text('Search chats'), findsOneWidget);

    await tester.tap(find.text('Friends'));
    await tester.pumpAndSettle();

    expect(find.text('Search friends'), findsOneWidget);
    expect(find.text('Message requests'), findsNothing);
    // Nadia's pending request (f-5), then Raka among the accepted friends.
    expect(find.byKey(const ValueKey('friend-request-f-5')), findsOneWidget);
    expect(find.text('Accept'), findsOneWidget);
    expect(find.byKey(const ValueKey('friend-u-raka')), findsOneWidget);
  });

  testWidgets('the archived Karaoke Night chat is read-only', (tester) async {
    await _pump(tester, '/chat/c-s5');

    expect(find.text('Karaoke Night'), findsOneWidget);
    expect(find.text('This chat is archived'), findsOneWidget);
    expect(find.text('Archived chat · read-only'), findsOneWidget);
    expect(_sendButton, findsNothing);
  });
}
