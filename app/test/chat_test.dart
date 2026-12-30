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
import 'package:tikum/core/widgets/feedback.dart' show TikumDialog;
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/image.dart';
import 'package:tikum/core/widgets/ticket.dart' show TikumPhotoStub;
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
      GoRoute(
        path: '/session/:id',
        builder: (context, state) =>
            Text('Session page ${state.pathParameters['id']}'),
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

final _dialogBlock = find.descendant(
  of: find.byType(TikumDialog),
  matching: find.text('Block'),
);

Future<Object?> _andreRequestStatus(TikumApi api) async =>
    asJson(await api.get('/chats/c-dm-andre'))['request_status'];

void main() {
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
        .whereType<TikumNetworkImage>()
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

  testWidgets("a session chat's row has the session's cover photo", (
    tester,
  ) async {
    await _pump(tester, '/inbox');
    final photo = find.descendant(
      of: find.byKey(const ValueKey('chat-c-s1')),
      matching: find.byType(TikumPhotoStub),
    );
    expect(
      tester.widget<TikumPhotoStub>(photo).imagePath,
      'assets/images/sessions/board-game-night.jpg',
    );
  });

  // From a notification the chat has no page behind it to go back to.
  for (final from in ['/inbox', '/chat/c-sunmori']) {
    testWidgets('leaving a group opened from $from ends in Messages, without '
        'it', (tester) async {
      await _pump(tester, from);
      if (from == '/inbox') {
        await tester.tap(find.text('Sunmori Crew'));
        await tester.pumpAndSettle();
      }

      await tester.tap(find.bySemanticsLabel('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Leave group'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Leave'));
      await tester.pumpAndSettle();

      expect(find.byType(ChatScreen), findsNothing);
      expect(find.byType(InboxScreen), findsOneWidget);
      expect(find.text('You left Sunmori Crew'), findsOneWidget);
      expect(find.text('Board Game Night'), findsOneWidget);
      expect(find.text('Sunmori Crew'), findsNothing);
    });
  }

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

  // A decline would tell the sender (403 MESSAGE_REQUEST_DECLINED).
  testWidgets('Block in Message requests hides the request, undeclined, until '
      'an unblock', (tester) async {
    final api = _testApi();
    await _pump(tester, '/message-requests', api: api);
    final card = find.byKey(const ValueKey('request-c-dm-andre'));

    await tester.tap(find.descendant(of: card, matching: find.text('Block')));
    await tester.pumpAndSettle();
    await tester.tap(_dialogBlock);
    await tester.pumpAndSettle();
    expect(find.text('Andre blocked'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(await _andreRequestStatus(api), 'pending');

    await ProviderScope.containerOf(
      tester.element(find.byType(MessageRequestsScreen)),
    ).read(socialActionsProvider).unblock('u-andre');
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
  });

  testWidgets("Block in a request's chat leaves it undeclined and shows the "
      'Unblock bar', (tester) async {
    final api = _testApi();
    await _pump(tester, '/chat/c-dm-andre', api: api);

    await tester.tap(find.bySemanticsLabel('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Block Andre'));
    await tester.pumpAndSettle();
    await tester.tap(_dialogBlock);
    await tester.pumpAndSettle();
    expect(find.text('Andre blocked'), findsOneWidget);
    expect(find.text('You blocked Andre. Tap to unblock.'), findsOneWidget);
    expect(await _andreRequestStatus(api), 'pending');

    await tester.tap(find.bySemanticsLabel('More options'));
    await tester.pumpAndSettle();
    expect(find.text('Report Andre'), findsOneWidget);
    expect(find.text('Block Andre'), findsNothing);
  });

  testWidgets('Sent requests cancels Lina only after confirming', (
    tester,
  ) async {
    await _pump(tester, '/inbox');
    await tester.tap(find.text('Friends'));
    await tester.pumpAndSettle();

    final lina = find.byKey(const ValueKey('sent-request-f-11'));
    final cancel = find.descendant(of: lina, matching: find.text('Requested'));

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

    await tester.tap(
      find.descendant(of: andre, matching: find.text('Add friend')),
    );
    await tester.pumpAndSettle();

    // Andre moves from People to Sent requests, with the same button.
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
      find.descendant(of: sent, matching: find.text('Requested')),
      findsOneWidget,
    );
  });

  testWidgets('Friends search lists friends and requests only once', (
    tester,
  ) async {
    await _pump(tester, '/inbox');
    await tester.tap(find.text('Friends'));
    await tester.pumpAndSettle();
    Future<void> search(String text) async {
      await tester.enterText(find.byType(TextField), text);
      // People is searched once typing pauses.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
    }

    await search('raka');
    expect(find.byKey(const ValueKey('friend-u-raka')), findsOneWidget);
    expect(find.byKey(const ValueKey('person-u-raka')), findsNothing);
    expect(find.text('No one else matches "raka"'), findsOneWidget);

    await search('nadia');
    expect(find.byKey(const ValueKey('friend-request-f-5')), findsOneWidget);
    expect(find.byKey(const ValueKey('person-u-nadia')), findsNothing);

    await search('lina');
    expect(find.byKey(const ValueKey('sent-request-f-11')), findsOneWidget);
    expect(find.byKey(const ValueKey('person-u-lina')), findsNothing);

    await search('zzz');
    expect(find.text('No one matches "zzz"'), findsOneWidget);
  });

  testWidgets('the archived Karaoke Night chat is read-only, and its bar '
      'opens the session', (tester) async {
    await _pump(tester, '/chat/c-s5');

    expect(find.text('Karaoke Night'), findsOneWidget);
    expect(find.text('Thu 20 Nov, 20:00'), findsOneWidget);
    expect(find.text('2 people'), findsOneWidget);
    expect(find.text('Kevin moved this to a new session'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(_sendButton, findsNothing);

    await tester.tap(find.text('Chat archived. Tap to view session.'));
    await tester.pumpAndSettle();
    expect(find.text('Session page s5'), findsOneWidget);
  });
}
