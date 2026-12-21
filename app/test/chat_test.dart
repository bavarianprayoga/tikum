import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/widgets/labels.dart' show TikumSectionTitle;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/models/json.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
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

/// Answers from the sample backend after a network-like delay.
class _SlowTransport implements ApiTransport {
  _SlowTransport(this._backend);

  final SampleBackend _backend;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// The Inbox and the chat screen behind a small router.
Future<void> _pump(
  WidgetTester tester,
  String location, {
  TikumApi? api,
}) async {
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
      overrides: [apiProvider.overrideWithValue(api ?? _testApi())],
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
    expect(find.text("You can't send messages here"), findsNothing);

    await tester.enterText(find.byType(TextField), 'Hello');
    await tester.pump();
    await tester.tap(_sendButton);
    await tester.pumpAndSettle();

    expect(find.text('Hello'), findsOneWidget);
    // The ✓ inside the bubble announces "Sent".
    expect(find.bySemanticsLabel(RegExp(r'\bSent$')), findsWidgets);
  });

  // Profile photos showed as initials everywhere but the profile screens.
  testWidgets("a person's photo shows in Messages and on their bubbles", (
    tester,
  ) async {
    String photoOf(String id) => 'https://example.com/$id.jpg';
    final api = TikumApi(
      backend: SampleBackend(
        loadAsset: (key) async {
          final text = File(key).readAsStringSync();
          if (!key.endsWith('/people.json')) return text;
          return jsonEncode([
            for (final p in asJsonList(jsonDecode(text)))
              {...p, 'photo_path': photoOf(p['id'] as String)},
          ]);
        },
      ),
    );
    Iterable<String> photosIn(Finder of) => tester
        .widgetList<Image>(
          find.descendant(of: of, matching: find.byType(Image)),
        )
        .map((i) => i.image)
        .whereType<NetworkImage>()
        .map((i) => i.url);

    await _pump(tester, '/inbox', api: api);
    expect(photosIn(find.byKey(const ValueKey('chat-c-dm-sari'))), [
      photoOf('u-sari'),
    ]);

    await tester.tap(find.text('Board Game Night'));
    await tester.pumpAndSettle();
    final lina = find.byWidgetPredicate(
      (w) => w is TikumChatBubble && w.senderName == 'Lina',
    );
    expect(photosIn(lina), [photoOf('u-lina')]);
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

  // Audit B6: a second tap sent a second PATCH, whose 409 toast replaced
  // "Message request deleted".
  testWidgets('a double tap on Delete deletes the request once', (
    tester,
  ) async {
    final backend = SampleBackend(
      loadAsset: (key) async => File(key).readAsStringSync(),
    );
    await _pump(
      tester,
      '/message-requests',
      api: TikumApi(backend: backend, live: _SlowTransport(backend)),
    );
    final delete = find.descendant(
      of: find.byKey(const ValueKey('request-c-dm-andre')),
      matching: find.text('Delete'),
    );

    await tester.tap(delete);
    await tester.pump(const Duration(milliseconds: 100));
    // The first PATCH is still in flight: the button works, untappable.
    await tester.tap(delete, warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(find.text('Message request deleted'), findsOneWidget);
    expect(find.text('Deleted'), findsOneWidget);
    // The list reloads without it, and the card folds away.
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Deleted'), findsNothing);
  });

  testWidgets('Friends shows friend requests and all friends', (tester) async {
    await _pump(tester, '/inbox');
    expect(find.text('Search chats'), findsOneWidget);

    await tester.tap(find.text('Friends'));
    await tester.pumpAndSettle();

    expect(find.text('Search by name or username'), findsOneWidget);
    expect(find.text('Message requests'), findsNothing);
    // Nadia's pending request (f-5), my request to Lina (f-11), then Raka
    // among the accepted friends.
    expect(find.byKey(const ValueKey('friend-request-f-5')), findsOneWidget);
    expect(find.text('Accept'), findsOneWidget);
    expect(find.text('Sent requests'), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(TikumSectionTitle, 'Sent requests'),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    final lina = find.byKey(const ValueKey('sent-request-f-11'));
    expect(lina, findsOneWidget);
    expect(
      find.descendant(of: lina, matching: find.text('@lina · Sent 22h ago')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('friend-u-raka')), findsOneWidget);
    expect(find.text('People'), findsNothing);
  });

  testWidgets('Sent requests cancels Lina only after confirming', (
    tester,
  ) async {
    await _pump(tester, '/inbox');
    await tester.tap(find.text('Friends'));
    await tester.pumpAndSettle();

    final lina = find.byKey(const ValueKey('sent-request-f-11'));
    final cancel = find.descendant(of: lina, matching: find.text('Cancel'));

    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.text('Cancel your friend request to Lina?'), findsOneWidget);
    await tester.tap(find.text('Keep request'));
    await tester.pumpAndSettle();
    expect(lina, findsOneWidget);

    await tester.tap(cancel);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel request'));
    await tester.pumpAndSettle();

    expect(find.text('Friend request cancelled'), findsOneWidget);
    expect(lina, findsNothing);
    expect(find.textContaining('Sent requests'), findsNothing);
  });

  testWidgets('Friends search finds other people; Add sends a request', (
    tester,
  ) async {
    await _pump(tester, '/inbox');
    await tester.tap(find.text('Friends'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'andre');
    await tester.pumpAndSettle();

    // Andre isn't a friend: no friends section, just People.
    expect(find.text('All friends'), findsNothing);
    expect(find.text('People'), findsOneWidget);
    final andre = find.byKey(const ValueKey('person-u-andre'));
    expect(andre, findsOneWidget);

    await tester.tap(find.descendant(of: andre, matching: find.text('Add')));
    await tester.pumpAndSettle();

    // Andre moves from People to Sent requests, with Cancel.
    expect(find.text('Friend request sent'), findsOneWidget);
    expect(andre, findsNothing);
    expect(find.text('Sent requests'), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(TikumSectionTitle, 'Sent requests'),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    final sent = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('sent-request-'),
    );
    expect(
      find.descendant(of: sent, matching: find.text('Andre Putra')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sent, matching: find.text('Cancel')),
      findsOneWidget,
    );
  });

  testWidgets('Friends search lists friends and requests only once', (
    tester,
  ) async {
    await _pump(tester, '/inbox');
    await tester.tap(find.text('Friends'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'raka');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('friend-u-raka')), findsOneWidget);
    expect(find.byKey(const ValueKey('person-u-raka')), findsNothing);
    expect(find.text('No one else matches "raka"'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'nadia');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('friend-request-f-5')), findsOneWidget);
    expect(find.byKey(const ValueKey('person-u-nadia')), findsNothing);

    await tester.enterText(find.byType(TextField), 'lina');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sent-request-f-11')), findsOneWidget);
    expect(find.byKey(const ValueKey('person-u-lina')), findsNothing);

    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('No one matches "zzz"'), findsOneWidget);
  });

  testWidgets('the archived Karaoke Night chat is read-only', (tester) async {
    await _pump(tester, '/chat/c-s5');

    expect(find.text('Karaoke Night'), findsOneWidget);
    expect(find.text('Thu 20 Nov, 20:00'), findsOneWidget);
    expect(find.text('archived'), findsOneWidget);
    expect(find.text('This chat is archived'), findsOneWidget);
    expect(find.text("You can't send messages here"), findsOneWidget);
    expect(_sendButton, findsNothing);
  });
}
