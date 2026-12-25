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
}
