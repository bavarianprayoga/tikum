import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tikum/core/api/chat_live.dart';

import 'real_http.dart';

void main() {
  // supabase_flutter gives Realtime the token of a sign-in and of a refresh,
  // not of a reset link: chats stayed silent until the next refresh, up to
  // an hour later.
  test('Realtime gets the token of a reset link', () async {
    useRealHttp();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      // GET /user, for the link's token.
      request.response
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode({
            'id': 'u-alvin',
            'aud': 'authenticated',
            'created_at': '2025-11-01T00:00:00Z',
            'app_metadata': <String, Object?>{},
            'user_metadata': <String, Object?>{},
          }),
        );
      await request.response.close();
    });
    final client = SupabaseClient(
      'http://127.0.0.1:${server.port}',
      'publishable-key',
      authOptions: const AuthClientOptions(
        autoRefreshToken: false,
        authFlowType: AuthFlowType.implicit,
      ),
    );
    addTearDown(client.dispose);
    SupabaseChatLive(client);

    await client.auth.getSessionFromUrl(
      Uri.parse(
        'tikum://auth-callback#access_token=link-token&expires_in=3600'
        '&refresh_token=refresh&token_type=bearer&type=recovery',
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(client.realtime.accessToken, 'link-token');
  });

  test('a change in the room comes with its time, if it can be read', () {
    // Nothing listens there, and closing would wait 6 s for an answer.
    final client = SupabaseClient(
      'http://127.0.0.1:1',
      'publishable-key',
      realtimeClientOptions: const RealtimeClientOptions(
        connectionCloseTimeout: Duration.zero,
      ),
    );
    addTearDown(client.dispose);
    final changes = <DateTime?>[];
    SupabaseChatLive(client).watch(
      'c-1',
      meId: 'u-alvin',
      onMessage: (_) {},
      onRoomChange: ([changedAt]) => changes.add(changedAt),
      onTyping: (_, _) {},
    );
    DateTime? timeOf(Object? changedAt) {
      changes.clear();
      client.getChannels().single.trigger('postgres_changes', {
        'ids': [2],
        'data': {
          'schema': 'public',
          'table': 'chat_room_changes',
          'commit_timestamp': '2025-11-14T12:30:00.200Z',
          'type': 'UPDATE',
          'columns': [
            {'name': 'chat_room_id', 'type': 'uuid'},
            {'name': 'changed_at', 'type': 'timestamptz'},
          ],
          'record': {'chat_room_id': 'c-1', 'changed_at': changedAt},
          'old_record': <String, Object?>{},
        },
      });
      // Not joined, the channel hands it to the callback of `messages` first.
      expect(changes, hasLength(2));
      return changes.last;
    }

    expect(
      timeOf('2025-11-14T12:30:00.123456+00:00'),
      DateTime.utc(2025, 11, 14, 12, 30, 0, 123, 456),
    );
    expect(timeOf('soon'), isNull);
    expect(timeOf(null), isNull);
  });
}
