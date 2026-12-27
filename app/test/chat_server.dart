import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/chat_live.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart';
import 'package:tikum/core/clock.dart' show jakartaIso;
import 'package:tikum/core/local_store.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/features/chats/chat_screen.dart';

import 'test_app.dart';

/// The API with one direct chat, between Alvin and Tika, that is longer than
/// a page: GET /chats/{id}/messages pages as chats.md § GET
/// /chats/{id}/messages says (`before`, `after`, `around`, `limit`), which
/// the sample backend doesn't. It keeps the requests, so a test can count
/// them. The sample backend answers everything else.
class ChatServer implements ApiTransport {
  ChatServer(int count) {
    for (var i = 0; i < count; i++) {
      write(i.isEven ? 'u-tika' : 'u-alvin', 'Message $i', id: 'm-$i');
    }
  }

  static const room = 'c-dm-tika';

  final SampleBackend backend = fileBackedBackend();
  final _messages = <Map<String, Object?>>[];
  final _reads = <String, String>{};

  /// GET requests as (path, query).
  final gets = <(String, Map<String, String>)>[];

  /// The other requests as (method, path, body).
  final writes = <(String, String, Object?)>[];

  /// The pinned message's id.
  String? pinned;

  /// Every request fails as without a connection.
  bool offline = false;

  /// The chat's own requests fail with a 500.
  bool broken = false;

  /// GET /chats/{id} fails, and nothing else.
  bool brokenRoom = false;

  /// The chat's GETs and sends wait for this.
  Completer<void>? hold;

  /// Only the GETs with this query parameter wait for [hold].
  String? holdOnly;

  /// Sends are stored, but their answers are lost once [hold] completes.
  bool loseAnswers = false;

  /// Older pages fail with a 500.
  bool brokenOlder = false;

  /// Uploads that Storage no longer has.
  final deletedFiles = <Object?>{};

  /// Messages answered to GETs since the last [clear].
  int get sent => _answered;
  int _answered = 0;

  void clear() {
    gets.clear();
    writes.clear();
    _answered = 0;
  }

  List<String> get ids => [for (final m in _messages) m['id'] as String];

  List<Map<String, String>> get messageGets => [
    for (final (path, query) in gets)
      if (path == '/chats/$room/messages') query,
  ];
  int get roomGets => gets.where((g) => g.$1 == '/chats/$room').length;

  Map<String, Object?> _person(String id) => {
    'id': id,
    'username': id.substring(2),
    'name': id == 'u-tika' ? 'Tika' : 'Alvin',
    'photo_path': null,
    'photo_url': null,
    'relationship': id == 'u-alvin' ? 'none' : 'friends',
  };

  Map<String, Object?> _find(String id) =>
      _messages.firstWhere((m) => m['id'] == id);

  /// Stores a message, a minute after the last one.
  Map<String, Object?> write(
    String sender,
    String content, {
    String? id,
    String? replyTo,
  }) {
    final m = <String, Object?>{
      'id': id ?? 'm-${_messages.length}',
      'chat_room_id': room,
      'sender': _person(sender),
      'kind': 'text',
      'content': content,
      'reply_to_id': replyTo,
      'reactions': <Object?>[],
      'attachments': <Object?>[],
      'mentions': <Object?>[],
      'sent_at': jakartaIso(
        DateTime.utc(2025, 11).add(Duration(minutes: _messages.length)),
      ),
      'edited_at': null,
      'unsent_at': null,
    };
    _messages.add(m);
    return m;
  }

  void unsend(String id) => _find(id)
    ..['unsent_at'] = _messages.last['sent_at']
    ..['content'] = null;

  void react(String id, String user, String emoji) => _find(id)['reactions'] = [
    {
      'emoji': emoji,
      'users': [_person(user)],
    },
  ];

  /// [user] has read the chat, up to message [id] or to the newest one.
  void readBy(String user, [String? id]) => _reads[user] =
      (id == null ? _messages.last : _find(id))['sent_at'] as String;

  /// [user] reads the chat at [time], to the microsecond as the database has
  /// it. The API answers it to the millisecond.
  void readAt(String user, DateTime time) =>
      _reads[user] = DateTime.fromMillisecondsSinceEpoch(
        time.millisecondsSinceEpoch,
        isUtc: true,
      ).toIso8601String();

  Map<String, Object?> _quote(String id) {
    final m = _find(id);
    return {
      'id': id,
      'sender': m['sender'],
      'content': m['content'],
      'location': null,
      'media_types': <Object?>[],
      'sent_at': m['sent_at'],
      'unsent_at': m['unsent_at'],
    };
  }

  Map<String, Object?> _json(Map<String, Object?> m) {
    final quoted = m['reply_to_id'] as String?;
    return {...m, 'reply_to': quoted == null ? null : _quote(quoted)};
  }

  /// Message [id] as the API answers it.
  Map<String, Object?> message(String id) => _json(_find(id));

  Map<String, Object?> _page(Map<String, String> query) {
    final limit = int.parse(query['limit'] ?? '30');
    int at(String cursor) {
      final i = _messages.indexWhere((m) => m['id'] == cursor);
      if (i >= 0) return i;
      throw const TikumApiException(
        400,
        'The cursor is not a message of this chat',
        code: 'VALIDATION_FAILED',
      );
    }

    Iterable<Map<String, Object?>> rows;
    if (query['around'] case final around?) {
      final i = at(around);
      final half = limit ~/ 2;
      rows = _messages.sublist(
        (i - half).clamp(0, i),
        (i + half + 1).clamp(0, _messages.length),
      );
      _answered += rows.length;
      return {
        'items': [for (final m in rows) _json(m)],
        'next_cursor': null,
      };
    }
    rows = switch (query) {
      {'after': final after} => _messages.skip(at(after) + 1),
      {'before': final before} => _messages.sublist(0, at(before)).reversed,
      _ => _messages.reversed,
    };
    final page = rows.take(limit).toList();
    _answered += page.length;
    return {
      'items': [for (final m in page) _json(m)],
      'next_cursor': rows.length > limit ? page.last['id'] : null,
    };
  }

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'GET') {
      gets.add((path, {...?query}));
    } else {
      writes.add((method, path, body));
    }
    if (offline) {
      throw const TikumApiException(0, connectionErrorMessage);
    }
    if (!path.startsWith('/chats/$room')) {
      return backend.handle(method, path, query: query, body: body);
    }
    if (broken) throw const TikumApiException(500, genericErrorMessage);
    if (method == 'GET' && path == '/chats/$room/messages') {
      if (brokenOlder && (query?.containsKey('before') ?? false)) {
        throw const TikumApiException(500, genericErrorMessage);
      }
      final page = _page({...?query});
      if (holdOnly == null || (query?.containsKey(holdOnly) ?? false)) {
        await hold?.future;
      }
      return page;
    }
    if (method == 'GET' && path == '/chats/$room') {
      if (brokenRoom) throw const TikumApiException(400, genericErrorMessage);
      final answer = Map<String, Object?>.of(
        await backend.handle(method, path) as Map<String, Object?>,
      );
      answer['members'] = [
        for (final id in ['u-alvin', 'u-tika'])
          {'user': _person(id), 'joined_at': null, 'last_read_at': _reads[id]},
      ];
      final pin = pinned;
      answer['pinned_message'] = pin == null ? null : _quote(pin);
      final read = _reads['u-alvin'];
      answer['unread_count'] = _messages
          .where(
            (m) =>
                m['sender'] != null &&
                (m['sender']! as Map)['id'] != 'u-alvin' &&
                (read == null || (m['sent_at']! as String).compareTo(read) > 0),
          )
          .length;
      if (holdOnly == null) await hold?.future;
      return answer;
    }
    if (method == 'POST' && path == '/chats/$room/messages') {
      if (holdOnly == null && !loseAnswers) await hold?.future;
      final m = body! as Map<String, Object?>;
      final files = m['attachments'] as List<Object?>? ?? const [];
      if (files.any((f) => deletedFiles.contains((f! as Map)['file_path']))) {
        throw const TikumApiException(
          400,
          genericErrorMessage,
          code: 'INVALID_FILE_PATH',
        );
      }
      final stored = _messages.where((s) => s['id'] == m['id']).firstOrNull;
      final answer = _json(
        stored ??
            write(
              'u-alvin',
              m['content'] as String? ?? '',
              id: m['id'] as String,
            ),
      );
      if (loseAnswers) {
        await hold?.future;
        throw const TikumApiException(0, connectionErrorMessage);
      }
      return answer;
    }
    if (method == 'POST' && path == '/chats/$room/read') {
      readBy('u-alvin');
      return null;
    }
    return backend.handle(method, path, query: query, body: body);
  }
}

/// The device store in memory: the files of the real one don't move in a
/// widget test's time.
class MemoryStore extends Fake implements LocalStore {
  final kept = <String, Object?>{};

  @override
  String get userId => 'u-alvin';

  @override
  Future<Object?> read(String key) async => kept[key];

  @override
  Future<void> write(String key, Object? json) async => kept[key] = json;

  @override
  Future<void> delete(String key) async => kept.remove(key);
}

/// Supabase Realtime for the open chat: the test calls what the screen gave.
class ChatEvents implements ChatLive, ChatChannel {
  late void Function(String messageId) onMessage;
  late void Function([DateTime? changedAt]) onRoomChange;
  late void Function(String userId, bool typing) onTyping;

  @override
  ChatChannel watch(
    String chatRoomId, {
    required String meId,
    required void Function(String messageId) onMessage,
    required void Function([DateTime? changedAt]) onRoomChange,
    required void Function(String userId, bool typing) onTyping,
  }) {
    this
      ..onMessage = onMessage
      ..onRoomChange = onRoomChange
      ..onTyping = onTyping;
    return this;
  }

  @override
  void sendTyping(bool typing) {}

  @override
  void close() {}
}

/// Opens the chat again from the page under it.
void openServerChat(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/chat');

/// Opens [server]'s chat over an empty page, in the 412x917 Figma frame.
Future<ChatEvents> pumpServerChat(
  WidgetTester tester,
  ChatServer server, {
  bool reduced = false,
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = const Size(412, 917);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final events = ChatEvents();
  final router = GoRouter(
    initialLocation: '/chat',
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const Scaffold(),
        routes: [
          GoRoute(
            path: 'chat',
            builder: (context, state) =>
                const ChatScreen(chatId: ChatServer.room),
          ),
          GoRoute(
            path: 'profile',
            builder: (context, state) => const Scaffold(),
          ),
        ],
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: server.backend, live: server),
        ),
        chatLiveProvider.overrideWithValue(events),
        ...overrides,
      ],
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
  return events;
}
