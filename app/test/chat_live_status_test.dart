import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/chat_live.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/format.dart' show lastSeenLabel;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/features/chats/chat_screen.dart';
import 'package:tikum/features/users/settings_screen.dart';

import 'test_app.dart';

/// The channel [_FakeChatLive] hands out: records what the screen sends.
class _FakeChannel implements ChatChannel {
  final sent = <bool>[];
  bool closed = false;

  @override
  void sendTyping(bool typing) => sent.add(typing);

  @override
  void close() => closed = true;
}

/// Stands in for Supabase Realtime: keeps the screen's callbacks so the
/// test can fire typing events.
class _FakeChatLive implements ChatLive {
  final channel = _FakeChannel();
  String? meId;
  void Function()? onMessage;
  void Function(String userId, bool typing)? onTyping;

  @override
  ChatChannel watch(
    String chatRoomId, {
    required String meId,
    required void Function() onMessage,
    required void Function() onRoomChange,
    required void Function(String userId, bool typing) onTyping,
  }) {
    this.meId = meId;
    this.onMessage = onMessage;
    this.onTyping = onTyping;
    return channel;
  }
}

/// Answers from the sample backend and records every request as
/// `METHOD /path` with its body. With [overrideLastSeen], GET /chats/{id}
/// answers [lastSeen] as `other_last_seen_at`.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  final calls = <String>[];
  final bodies = <Object?>[];
  bool overrideLastSeen = false;
  String? lastSeen;

  int count(String call) => calls.where((c) => c == call).length;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    calls.add('$method $path');
    bodies.add(body);
    final answer = await _backend.handle(
      method,
      path,
      query: query,
      body: body,
    );
    final room = RegExp(r'^/chats/[^/]+$').hasMatch(path);
    if (method == 'GET' && room && overrideLastSeen) {
      return <String, Object?>{
        ...answer as Map<String, Object?>,
        'other_last_seen_at': lastSeen,
      };
    }
    return answer;
  }
}

/// Chat [chatId] as Alvin with [live] as the Realtime channel.
Future<void> _pumpChat(
  WidgetTester tester,
  String chatId, {
  _FakeChatLive? live,
  TikumApi? api,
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
        apiProvider.overrideWithValue(api ?? fileBackedApi()),
        if (live != null) chatLiveProvider.overrideWithValue(live),
      ],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

final _sendButton = find.byWidgetPredicate(
  (w) => w is TikumIcon && w.icon == TikumIcons.send,
);

void main() {
  group('typing, shown', () {
    testWidgets("a direct chat shows the other member's typing… for 5 s", (
      tester,
    ) async {
      final live = _FakeChatLive();
      await _pumpChat(tester, 'c-dm-tika', live: live);
      expect(live.meId, 'u-alvin');

      live.onTyping!('u-tika', true);
      await tester.pump();
      expect(find.text('typing…'), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
      expect(find.text('typing…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('typing…'), findsNothing);
    });

    testWidgets('typing: false removes it at once', (tester) async {
      final live = _FakeChatLive();
      await _pumpChat(tester, 'c-dm-tika', live: live);

      live.onTyping!('u-tika', true);
      await tester.pump();
      expect(find.text('typing…'), findsOneWidget);
      live.onTyping!('u-tika', false);
      await tester.pumpAndSettle();
      expect(find.text('typing…'), findsNothing);
    });

    testWidgets('my own id and a non-member are ignored', (tester) async {
      final live = _FakeChatLive();
      await _pumpChat(tester, 'c-dm-tika', live: live);

      live.onTyping!('u-alvin', true);
      live.onTyping!('u-bima', true);
      await tester.pumpAndSettle();
      expect(find.text('typing…'), findsNothing);
    });

    testWidgets('a session chat names who types: one, two, three', (
      tester,
    ) async {
      final live = _FakeChatLive();
      await _pumpChat(tester, 'c-s1', live: live);

      live.onTyping!('u-bima', true);
      await tester.pumpAndSettle();
      expect(find.text('Bima is typing…'), findsOneWidget);
      expect(find.text('Board Game Night'), findsOneWidget);
      expect(find.text('Fri 14 Nov, 19:00'), findsOneWidget);

      // Names follow the member list: Raka joined before Bima.
      live.onTyping!('u-raka', true);
      await tester.pumpAndSettle();
      expect(find.text('Raka and Bima are typing…'), findsOneWidget);

      live.onTyping!('u-lina', true);
      await tester.pumpAndSettle();
      expect(find.text('3 people are typing…'), findsOneWidget);
    });
  });

  group('typing, sent', () {
    testWidgets('true once, again after 3 s; sending sends false', (
      tester,
    ) async {
      final live = _FakeChatLive();
      await _pumpChat(tester, 'c-dm-tika', live: live);
      final sent = live.channel.sent;

      await tester.enterText(find.byType(TextField), 'H');
      await tester.pump();
      expect(sent, [true]);
      await tester.enterText(find.byType(TextField), 'He');
      await tester.pump(const Duration(seconds: 1));
      expect(sent, [true]);

      await tester.pump(const Duration(seconds: 2));
      await tester.enterText(find.byType(TextField), 'Hel');
      await tester.pump();
      expect(sent, [true, true]);

      await tester.tap(_sendButton);
      await tester.pumpAndSettle();
      expect(sent, [true, true, false]);
    });

    testWidgets('clearing the field sends false once', (tester) async {
      final live = _FakeChatLive();
      await _pumpChat(tester, 'c-dm-tika', live: live);
      final sent = live.channel.sent;

      await tester.enterText(find.byType(TextField), 'Hi');
      await tester.pump();
      await tester.enterText(find.byType(TextField), '');
      await tester.pump();
      await tester.enterText(find.byType(TextField), '   ');
      await tester.pump();
      expect(sent, [true, false]);
    });

    testWidgets('clearing and typing again waits out the 3 s', (tester) async {
      final live = _FakeChatLive();
      await _pumpChat(tester, 'c-dm-tika', live: live);
      final sent = live.channel.sent;

      await tester.enterText(find.byType(TextField), 'H');
      await tester.pump();
      await tester.enterText(find.byType(TextField), '');
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'H');
      await tester.pump();
      expect(sent, [true, false]);

      await tester.pump(const Duration(seconds: 3));
      await tester.enterText(find.byType(TextField), 'Hi');
      await tester.pump();
      expect(sent, [true, false, true]);
    });

    testWidgets("editing a sent message isn't typing", (tester) async {
      tester.view.physicalSize = const Size(1236, 2751);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final live = _FakeChatLive();
      await _pumpChat(tester, 'c-dm-tika', live: live);
      final sent = live.channel.sent;

      await tester.enterText(find.byType(TextField), 'See you at 8');
      await tester.pump();
      await tester.tap(_sendButton);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      expect(sent, [true, false]);

      await tester.longPress(find.text('See you at 8').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(find.text('Edit message'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'See you at 9');
      await tester.pump();
      expect(sent, [true, false]);

      await tester.tap(find.bySemanticsLabel('Save edit'));
      await tester.pumpAndSettle();
      expect(sent, [true, false]);
    });

    testWidgets('nothing is sent as the recipient of a message request', (
      tester,
    ) async {
      final live = _FakeChatLive();
      await _pumpChat(tester, 'c-dm-andre', live: live);

      await tester.enterText(find.byType(TextField), 'Hi');
      await tester.pump();
      expect(live.channel.sent, isEmpty);
    });

    testWidgets('leaving the chat sends false and closes the channel', (
      tester,
    ) async {
      final live = _FakeChatLive();
      await _pumpChat(tester, 'c-dm-tika', live: live);

      await tester.enterText(find.byType(TextField), 'Hi');
      await tester.pump();
      expect(live.channel.closed, isFalse);

      await tester.pumpWidget(const SizedBox());
      expect(live.channel.sent, [true, false]);
      expect(live.channel.closed, isTrue);
    });
  });

  group('lastSeenLabel', () {
    final now = DateTime.parse('2025-11-14T19:30:00+07:00');
    String? label(String? at) =>
        lastSeenLabel(at == null ? null : DateTime.parse(at), now: now);

    test('null is hidden', () => expect(label(null), isNull));

    test('under 2 minutes, or after now, is online', () {
      expect(label('2025-11-14T19:28:30+07:00'), 'online');
      expect(label('2025-11-14T19:31:00+07:00'), 'online');
      expect(label('2025-11-14T19:28:00+07:00'), 'last seen today at 19:28');
    });

    test('today and yesterday (Jakarta days)', () {
      expect(label('2025-11-14T08:15:00+07:00'), 'last seen today at 08:15');
      expect(
        label('2025-11-13T21:03:00+07:00'),
        'last seen yesterday at 21:03',
      );
      // 23:30 UTC on the 12th is 06:30 on the 13th in Jakarta.
      expect(label('2025-11-12T23:30:00Z'), 'last seen yesterday at 06:30');
    });

    test('older: the date, with the year when it differs', () {
      expect(label('2025-03-09T10:00:00+07:00'), 'last seen 9 Mar');
      expect(label('2024-12-09T10:00:00+07:00'), 'last seen 9 Dec 2024');
    });
  });

  group('last seen in the header', () {
    testWidgets('online, last seen today, or the room subtitle', (
      tester,
    ) async {
      final backend = fileBackedBackend();
      final transport = _Transport(backend)
        ..overrideLastSeen = true
        ..lastSeen = '2025-11-14T19:29:30+07:00';
      await _pumpChat(
        tester,
        'c-dm-raka',
        api: TikumApi(backend: backend, live: transport),
      );
      expect(find.text('online'), findsOneWidget);

      transport.lastSeen = '2025-11-14T08:15:00+07:00';
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(find.text('last seen today at 08:15'), findsOneWidget);

      transport.lastSeen = null;
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(find.text('Friend'), findsOneWidget);
    });

    testWidgets('the sample data: Sari is online', (tester) async {
      await _pumpChat(tester, 'c-dm-sari');
      expect(find.text('online'), findsOneWidget);
    });

    testWidgets('the sample data: Raka was here 3 h ago', (tester) async {
      await _pumpChat(tester, 'c-dm-raka');
      expect(find.text('last seen today at 16:30'), findsOneWidget);
    });

    testWidgets('the minute refresh refetches the room, not the messages', (
      tester,
    ) async {
      final backend = fileBackedBackend();
      final transport = _Transport(backend);
      await _pumpChat(
        tester,
        'c-dm-raka',
        api: TikumApi(backend: backend, live: transport),
      );
      final rooms = transport.count('GET /chats/c-dm-raka');
      final pages = transport.count('GET /chats/c-dm-raka/messages');

      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();

      expect(transport.count('GET /chats/c-dm-raka'), rooms + 1);
      expect(transport.count('GET /chats/c-dm-raka/messages'), pages);
    });

    testWidgets('a reload of the room shows its newer last seen and the '
        'refresh waits a minute from it', (tester) async {
      final backend = fileBackedBackend();
      final transport = _Transport(backend)
        ..overrideLastSeen = true
        ..lastSeen = '2025-11-14T08:15:00+07:00';
      final live = _FakeChatLive();
      await _pumpChat(
        tester,
        'c-dm-raka',
        live: live,
        api: TikumApi(backend: backend, live: transport),
      );
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(find.text('last seen today at 08:15'), findsOneWidget);

      // Raka writes: the room reloads with Raka online.
      await tester.pump(const Duration(seconds: 30));
      transport.lastSeen = '2025-11-14T19:29:30+07:00';
      live.onMessage!();
      await tester.pumpAndSettle();
      expect(find.text('online'), findsOneWidget);

      final rooms = transport.count('GET /chats/c-dm-raka');
      await tester.pump(const Duration(seconds: 45));
      expect(transport.count('GET /chats/c-dm-raka'), rooms);
      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();
      expect(transport.count('GET /chats/c-dm-raka'), rooms + 1);
    });

    testWidgets('no refresh in the background, again once back', (
      tester,
    ) async {
      final backend = fileBackedBackend();
      final transport = _Transport(backend);
      await _pumpChat(
        tester,
        'c-dm-raka',
        api: TikumApi(backend: backend, live: transport),
      );
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      final rooms = transport.count('GET /chats/c-dm-raka');

      // Home: Android goes through inactive and hidden to paused.
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump(const Duration(minutes: 3));
      await tester.pumpAndSettle();
      expect(transport.count('GET /chats/c-dm-raka'), rooms);

      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(transport.count('GET /chats/c-dm-raka'), rooms + 1);
    });

    testWidgets('no refresh while my own last seen is Nobody', (tester) async {
      final backend = fileBackedBackend();
      final transport = _Transport(backend);
      final api = TikumApi(backend: backend, live: transport);
      await api.patch('/me', body: {'last_seen_visibility': 'nobody'});
      await _pumpChat(tester, 'c-dm-raka', api: api);
      final rooms = transport.count('GET /chats/c-dm-raka');

      await tester.pump(const Duration(minutes: 2));
      await tester.pumpAndSettle();
      expect(transport.count('GET /chats/c-dm-raka'), rooms);
    });
  });

  group('blocks', () {
    testWidgets('the composer of a chat with someone I blocked is the Unblock '
        'bar', (tester) async {
      final api = fileBackedApi();
      await api.post('/blocks', body: {'user_id': 'u-tika'});
      await _pumpChat(tester, 'c-dm-tika', api: api);

      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.text('You blocked Tika. Tap to unblock.'));
      await tester.pumpAndSettle();
      expect(find.text('Unblock Tika?'), findsOneWidget);

      await tester.tap(find.text('Unblock'));
      await tester.pumpAndSettle();
      expect(find.text('Tika unblocked'), findsOneWidget);
      expect(find.text('You blocked Tika. Tap to unblock.'), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
    });

    testWidgets('a send refused with MESSAGE_NOT_ALLOWED offers Unblock', (
      tester,
    ) async {
      final api = fileBackedApi();
      await _pumpChat(tester, 'c-dm-tika', api: api);
      // Blocked on another device: this one doesn't know yet.
      await api.post('/blocks', body: {'user_id': 'u-tika'});

      await tester.enterText(find.byType(TextField), 'Hello');
      await tester.pump();
      await tester.tap(_sendButton);
      await tester.pumpAndSettle();

      expect(find.text('Unblock Tika to send a message?'), findsOneWidget);
      expect(find.text("You can't message this person"), findsNothing);

      await tester.tap(find.text('Unblock'));
      await tester.pumpAndSettle();
      expect(find.text('Tika unblocked'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      // The message stays, not sent, for Send again.
      expect(find.bySemanticsLabel(RegExp('Not sent')), findsWidgets);
    });
  });

  testWidgets('a queued refusal cannot cover a different route with Unblock', (
    tester,
  ) async {
    final api = fileBackedApi();
    await _pumpChat(tester, 'c-dm-tika', api: api);
    await api.post('/blocks', body: {'user_id': 'u-tika'});
    final context = tester.element(find.byType(ChatScreen));
    final container = ProviderScope.containerOf(context);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Other screen')),
      ),
    );
    await tester.pumpAndSettle();
    container.read(chatOutboxProvider('c-dm-tika').notifier).send('Hello');
    await tester.pumpAndSettle();

    expect(
      container.read(chatOutboxProvider('c-dm-tika')).single.errorCode,
      'MESSAGE_NOT_ALLOWED',
    );
    expect(find.text('Other screen'), findsOneWidget);
    expect(find.text('Unblock Tika to send a message?'), findsNothing);
  });

  testWidgets('two refused messages open one Unblock prompt', (tester) async {
    final api = fileBackedApi();
    await _pumpChat(tester, 'c-dm-tika', api: api);
    await api.post('/blocks', body: {'user_id': 'u-tika'});

    // Both queued before the first is refused.
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ChatScreen)),
    );
    container.read(chatOutboxProvider('c-dm-tika').notifier)
      ..send('Hello')
      ..send('Are you there?');
    await tester.pumpAndSettle();
    final refused = container
        .read(chatOutboxProvider('c-dm-tika'))
        .where((o) => o.errorCode == 'MESSAGE_NOT_ALLOWED');
    expect(refused, hasLength(2));
    expect(find.text('Unblock Tika to send a message?'), findsOneWidget);
  });

  group('settings', () {
    testWidgets('Who can see my last seen saves Nobody', (tester) async {
      final backend = fileBackedBackend();
      final transport = _Transport(backend);
      final router = GoRouter(
        initialLocation: '/settings',
        routes: [
          GoRoute(
            path: '/settings',
            builder: (context, state) => const SettingsScreen(),
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            apiProvider.overrideWithValue(
              TikumApi(backend: backend, live: transport),
            ),
          ],
          child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SettingsScreen)),
      );

      await tester.ensureVisible(find.text('Who can see my last seen'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          "If you choose Nobody, you won't see others' last "
          'seen either',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Who can see my last seen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nobody').last);
      await tester.pumpAndSettle();

      final patch = transport.calls.lastIndexOf('PATCH /me');
      expect(patch, isNot(-1));
      expect(transport.bodies[patch], {'last_seen_visibility': 'nobody'});
      expect(container.read(meProvider).value!.lastSeenVisibility, 'nobody');
    });
  });
}
