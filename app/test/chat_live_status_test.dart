import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/chat_live.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart'
    show ApiTransport, TikumApiException;
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/clock.dart' show tikumNow;
import 'package:tikum/core/format.dart' show lastSeenLabel;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/features/chats/chat_screen.dart';
import 'package:tikum/features/chats/media_viewer_screen.dart';
import 'package:tikum/features/users/settings_screen.dart';
import 'package:tikum/main.dart';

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
  void Function(String messageId)? onMessage;
  void Function([DateTime? changedAt])? onRoomChange;
  void Function(String userId, bool typing)? onTyping;

  @override
  ChatChannel watch(
    String chatRoomId, {
    required String meId,
    required void Function(String messageId) onMessage,
    required void Function([DateTime? changedAt]) onRoomChange,
    required void Function(String userId, bool typing) onTyping,
  }) {
    this.meId = meId;
    this.onMessage = onMessage;
    this.onRoomChange = onRoomChange;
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

  /// The next GET /chats/{id} is on its way until this completes.
  Completer<void>? holdRoom;

  /// Older pages of messages fail.
  bool failOlder = false;

  /// How long every answer takes.
  Duration latency = Duration.zero;

  /// Called with the id of a message I send before its POST is answered,
  /// as Realtime often does.
  void Function(String id)? onStored;

  int count(String call) => calls.where((c) => c == call).length;

  /// Tika's message [id] in our chat, sent now.
  Future<void> arrive(String id, String text) {
    _fromTika.add(id);
    return _backend.handle(
      'POST',
      '/chats/c-dm-tika/messages',
      body: {'id': id, 'content': text},
    );
  }

  final _fromTika = <String>{};

  /// The sample backend only sends as me: Tika's messages get Tika back.
  Object? _withSenders(Object? answer) => switch (answer) {
    {'items': final List<Object?> items} => {
      ...answer as Map<String, Object?>,
      'items': [
        for (final m in items.cast<Map<String, Object?>>())
          _fromTika.contains(m['id'])
              ? {
                  ...m,
                  'sender': {'id': 'u-tika', 'name': 'Tika', 'username': 't'},
                }
              : m,
      ],
    },
    _ => answer,
  };

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    calls.add('$method $path');
    bodies.add(body);
    if (latency > Duration.zero) await Future<void>.delayed(latency);
    if (failOlder && query?['before'] != null) {
      throw const TikumApiException(400, 'Failed');
    }
    final answer = _withSenders(
      await _backend.handle(method, path, query: query, body: body),
    );
    if (method == 'POST' && path.endsWith('/messages')) {
      onStored?.call((body! as Map)['id'] as String);
    }
    final room = RegExp(r'^/chats/[^/]+$').hasMatch(path);
    if (method == 'GET' && room && overrideLastSeen) {
      final seen = lastSeen;
      final hold = holdRoom;
      holdRoom = null;
      await hold?.future;
      return <String, Object?>{
        ...answer as Map<String, Object?>,
        'other_last_seen_at': seen,
      };
    }
    return answer;
  }
}

/// My chat with Tika as 120 messages from Tika, a minute apart: 'Message 1'
/// (a photo) to 'Message 120' at 18:00. I've read all but the last [unread].
SampleBackend _longChat({int unread = 0}) {
  String sentAt(int i) =>
      DateTime.parse('2025-11-14T18:00:00+07:00')
          .subtract(Duration(minutes: 120 - i))
          .toIso8601String();
  return SampleBackend(
    loadAsset: (key) async {
      final rows = jsonDecode(File(key).readAsStringSync());
      switch (key) {
        case 'assets/sample/messages.json':
          (rows as List)
            ..removeWhere((m) => (m as Map)['chat_room_id'] == 'c-dm-tika')
            ..addAll([
              for (var i = 1; i <= 120; i++)
                {
                  'id': 'm-$i',
                  'chat_room_id': 'c-dm-tika',
                  'sender_id': 'u-tika',
                  'content': 'Message $i',
                  'sent_at': sentAt(i),
                  'unsent_at': null,
                  'kind': 'text',
                },
            ]);
        case 'assets/sample/message_attachments.json':
          (rows as List).add({
            'id': 'a-1',
            'message_id': 'm-1',
            'file_path': 'assets/images/sessions/board-game-night.jpg',
            'media_type': 'photo',
            'duration_seconds': null,
          });
        case 'assets/sample/chat_members.json':
          for (final m in (rows as List).cast<Map<String, Object?>>()) {
            if (m['chat_room_id'] == 'c-dm-tika' && m['user_id'] == 'u-alvin') {
              m['last_read_at'] = sentAt(120 - unread);
            }
          }
      }
      return jsonEncode(rows);
    },
  );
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
      GoRoute(
        path: '/chat/:id/media/:messageId/:index',
        builder: (context, state) => MediaViewerScreen(
          chatId: state.pathParameters['id']!,
          messageId: state.pathParameters['messageId']!,
        ),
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

      // Raka reads the chat: the room reloads with Raka online.
      await tester.pump(const Duration(seconds: 30));
      transport.lastSeen = '2025-11-14T19:29:30+07:00';
      live.onRoomChange!();
      await tester.pumpAndSettle();
      expect(find.text('online'), findsOneWidget);

      final rooms = transport.count('GET /chats/c-dm-raka');
      await tester.pump(const Duration(seconds: 45));
      expect(transport.count('GET /chats/c-dm-raka'), rooms);
      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();
      expect(transport.count('GET /chats/c-dm-raka'), rooms + 1);
    });

    // As after a block: the room no longer has Raka's last seen.
    testWidgets('a refresh answered after the room reloaded changes nothing', (
      tester,
    ) async {
      final backend = fileBackedBackend();
      final transport = _Transport(backend)
        ..overrideLastSeen = true
        ..lastSeen = '2025-11-14T19:29:30+07:00';
      final live = _FakeChatLive();
      await _pumpChat(
        tester,
        'c-dm-raka',
        live: live,
        api: TikumApi(backend: backend, live: transport),
      );
      final late = transport.holdRoom = Completer<void>();
      await tester.pump(const Duration(minutes: 1));
      expect(transport.holdRoom, isNull);

      transport.lastSeen = null;
      live.onRoomChange!();
      await tester.pumpAndSettle();
      expect(find.text('online'), findsNothing);
      late.complete();
      await tester.pumpAndSettle();
      expect(find.text('online'), findsNothing);
      expect(find.text('Friend'), findsOneWidget);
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

  // Each of these once cost, or would show, the whole history.
  group('a long chat', () {
    const messages = 'GET /chats/c-dm-tika/messages';

    Future<(_FakeChatLive, _Transport)> pump(
      WidgetTester tester, {
      SampleBackend? backend,
    }) async {
      tester.view.physicalSize = const Size(1236, 2751);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final live = _FakeChatLive();
      final b = backend ?? _longChat();
      final transport = _Transport(b);
      await _pumpChat(
        tester,
        'c-dm-tika',
        live: live,
        api: TikumApi(backend: b, live: transport),
      );
      return (live, transport);
    }

    Future<void> scrollTo(WidgetTester tester, Finder finder) async {
      for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
        await tester.drag(find.byType(ChatScreen), const Offset(0, 600));
        await tester.pumpAndSettle();
      }
    }

    testWidgets('a message that comes in loads only what is new', (
      tester,
    ) async {
      final (live, transport) = await pump(tester);
      expect(transport.count(messages), 1);
      transport.calls.clear();

      await transport.arrive('m-new', 'Running late');
      live.onMessage!('m-new');
      await tester.pumpAndSettle();
      expect(find.text('Running late'), findsOneWidget);
      expect(transport.calls, [messages, 'POST /chats/c-dm-tika/read']);
    });

    testWidgets('a send loads it once, though it also comes over Realtime', (
      tester,
    ) async {
      final (live, transport) = await pump(tester);
      transport.calls.clear();
      transport.onStored = (id) => live.onMessage!(id);

      await tester.enterText(find.byType(TextField), 'On my way');
      await tester.pump();
      await tester.tap(_sendButton);
      await tester.pumpAndSettle();
      expect(find.text('On my way'), findsOneWidget);
      expect(transport.calls, ['POST /chats/c-dm-tika/messages', messages]);
    });

    testWidgets('scrolling up reaches the first message, also after a page '
        'failed', (tester) async {
      final (_, transport) = await pump(tester);
      transport.failOlder = true;
      final retry = find.text("Couldn't load older messages. Try again");
      await scrollTo(tester, retry);
      expect(find.text('Message 1'), findsNothing);

      transport.failOlder = false;
      // All the way up, out from under the header.
      await tester.drag(find.byType(ChatScreen), const Offset(0, 600));
      await tester.pumpAndSettle();
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(retry, findsNothing);
      await scrollTo(tester, find.text('Message 1'));
      expect(find.text('Message 1'), findsOneWidget);
    });

    testWidgets('the pinned bar jumps to a message that was not loaded', (
      tester,
    ) async {
      final backend = _longChat();
      await backend.handle(
        'PUT',
        '/chats/c-dm-tika/pinned-message',
        body: {'message_id': 'm-5'},
      );
      await pump(tester, backend: backend);
      expect(find.text('Message 5'), findsOneWidget);

      await tester.tap(find.text('Message 5'));
      await tester.pumpAndSettle();
      // In the bar and in its bubble.
      expect(find.text('Message 5'), findsNWidgets(2));
    });

    testWidgets("a jump to a message I deleted says it's gone, without "
        'loading the chat', (tester) async {
      final backend = _longChat();
      await backend.handle(
        'PUT',
        '/chats/c-dm-tika/pinned-message',
        body: {'message_id': 'm-5'},
      );
      final (_, transport) = await pump(tester, backend: backend);
      // On another device: this one doesn't know yet.
      await backend.handle('POST', '/chats/c-dm-tika/messages/m-5/hide');
      transport.calls.clear();

      await tester.tap(find.text('Message 5'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.text("This message isn't in the chat anymore"),
        findsOneWidget,
      );
      expect(transport.calls, [messages]);
      await tester.pumpAndSettle();
    });

    testWidgets('the unread divider counts more than a page', (tester) async {
      await pump(tester, backend: _longChat(unread: 45));
      expect(find.text('45 unread messages'), findsOneWidget);
      expect(
        tester.getTopLeft(find.byType(TikumUnreadDivider)).dy,
        lessThan(tester.getTopLeft(find.text('Message 76')).dy),
      );
    });

    testWidgets('a burst of changes keeps my place and reloads at most twice', (
      tester,
    ) async {
      final (live, transport) = await pump(tester);
      await scrollTo(tester, find.text('Message 1'));
      transport.calls.clear();

      for (var i = 0; i < 5; i++) {
        live.onRoomChange!();
      }
      await tester.pumpAndSettle();
      expect(find.text('Message 1'), findsOneWidget);
      expect(transport.count('GET /chats/c-dm-tika'), 2);
    });

    testWidgets('the viewer opens a photo of a message that was not loaded', (
      tester,
    ) async {
      await pump(tester);
      GoRouter.of(tester.element(find.byType(ChatScreen)))
          .push('/chat/c-dm-tika/media/m-1/0');
      await tester.pumpAndSettle();
      expect(find.byType(MediaViewerScreen), findsOneWidget);
      expect(find.text('Message 1'), findsOneWidget);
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

  group("the Social tab's lists behind a chat", () {
    const lists = 'GET /chats';
    const ms = Duration(milliseconds: 1);

    /// Long enough for the page's motion and every answer.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 30; i++) {
        await tester.pump(ms * 100);
      }
    }

    /// The app on the Social tab, each answer taking 300 ms, after [setUp].
    Future<(GoRouter, _FakeChatLive, _Transport)> openSocial(
      WidgetTester tester, {
      Future<void> Function(_Transport transport)? setUp,
    }) async {
      tester.view.physicalSize = const Size(1236, 2751);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final live = _FakeChatLive();
      final backend = fileBackedBackend();
      final transport = _Transport(backend);
      await setUp?.call(transport);
      await tester.pumpWidget(
        ProviderScope(
          retry: tikumRetry,
          overrides: [
            apiProvider.overrideWithValue(
              TikumApi(backend: backend, live: transport),
            ),
            authProvider.overrideWith(
              () => AuthNotifier(const Ready(sampleUserId)),
            ),
            chatLiveProvider.overrideWithValue(live),
            fixedLocation(),
          ],
          child: const TikumApp(),
        ),
      );
      await tester.pumpAndSettle();
      final router = GoRouter.of(tester.element(find.byType(Scaffold).first))
        ..go('/inbox');
      await tester.pumpAndSettle();
      transport
        ..latency = ms * 300
        ..calls.clear();
      return (router, live, transport);
    }

    int unread(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(Scaffold).first))
            .read(chatsProvider)
            .value!
            .firstWhere((c) => c.id == 'c-dm-tika')
            .unreadCount;

    /// Opens the chat; the channel is joined while the page slides in, or a
    /// change signal of [changedAt] comes.
    Future<void> openChat(
      WidgetTester tester,
      GoRouter router,
      _FakeChatLive live, {
      DateTime? changedAt,
    }) async {
      unawaited(router.push('/chat/c-dm-tika'));
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await tester.pump(ms * 100);
      }
      live.onRoomChange!(changedAt);
      await settle(tester);
      expect(find.byType(ChatScreen), findsOneWidget);
    }

    testWidgets('load once, on the way back, also for a reopened chat', (
      tester,
    ) async {
      final (router, live, transport) = await openSocial(tester);
      expect(unread(tester), 1);
      for (var visit = 1; visit <= 2; visit++) {
        await openChat(tester, router, live);
        expect(transport.count(lists), 0, reason: 'visit $visit, open');
        router.pop();
        await settle(tester);
        // Active, archived and requests.
        expect(transport.count(lists), 3, reason: 'visit $visit, back');
        expect(unread(tester), 0);
        transport.calls.clear();
      }
    });

    testWidgets('load on the way back when someone read meanwhile', (
      tester,
    ) async {
      final (router, live, transport) = await openSocial(tester);
      await openChat(tester, router, live, changedAt: tikumNow());
      expect(transport.count(lists), 0);
      router.pop();
      await settle(tester);
      expect(transport.count(lists), 3);
    });

    testWidgets('load on the way back under reduced motion', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final (router, live, transport) = await openSocial(tester);
      for (var visit = 1; visit <= 2; visit++) {
        await openChat(tester, router, live);
        expect(transport.count(lists), 0, reason: 'visit $visit, open');
        router.pop();
        await settle(tester);
        expect(transport.count(lists), 3, reason: 'visit $visit, back');
        transport.calls.clear();
      }
    });

    testWidgets('going back before the chat has slid in clears the badge', (
      tester,
    ) async {
      final (router, _, transport) = await openSocial(tester);
      transport.latency = ms * 150;
      unawaited(router.push('/chat/c-dm-tika'));
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await tester.pump(ms * 50);
      }
      expect(transport.count('POST /chats/c-dm-tika/read'), 1);
      router.pop();
      await settle(tester);
      expect(unread(tester), 0);
      expect(transport.count(lists), 3);
    });

    testWidgets('going back from a reopened chat before it has loaded still '
        'loads them', (tester) async {
      final (router, live, transport) = await openSocial(tester);
      await openChat(tester, router, live);
      router.pop();
      await settle(tester);
      transport.calls.clear();

      transport.latency = ms * 1000;
      await transport.arrive('m-new', 'Running late');
      unawaited(router.push('/chat/c-dm-tika'));
      await tester.pump();
      await tester.pump(ms * 100);
      await tester.pump(ms * 100);
      router.pop();
      await settle(tester);
      expect(transport.count(lists), 3);
      expect(find.text('You: Running late'), findsOneWidget);
    });

    testWidgets("someone's unsend while the chat is open shows on the way "
        'back', (tester) async {
      late _Transport server;
      final (router, live, transport) = await openSocial(
        tester,
        setUp: (t) => (server = t).arrive('m-new', 'Running late'),
      );
      expect(find.text('You: Running late'), findsOneWidget);
      await openChat(tester, router, live);
      await server._backend.handle('DELETE', '/chats/c-dm-tika/messages/m-new');
      live.onRoomChange!();
      await settle(tester);
      expect(transport.count(lists), 0);
      router.pop();
      await settle(tester);
      expect(transport.count(lists), 3);
      expect(find.text('You: Running late'), findsNothing);
    });

    testWidgets('load again for a change in a chat opened from a link', (
      tester,
    ) async {
      final live = _FakeChatLive();
      final backend = fileBackedBackend();
      final transport = _Transport(backend);
      await _pumpChat(
        tester,
        'c-dm-tika',
        live: live,
        api: TikumApi(backend: backend, live: transport),
      );
      final sub = ProviderScope.containerOf(
        tester.element(find.byType(ChatScreen)),
      ).listen(chatsProvider, (_, _) {});
      addTearDown(sub.close);
      await tester.pumpAndSettle();
      transport.calls.clear();
      live.onRoomChange!();
      await tester.pumpAndSettle();
      // Active and archived.
      expect(transport.count(lists), 2);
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
