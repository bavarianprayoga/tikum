import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/api/api_client.dart';
import 'package:tikum/core/api/tikum_api.dart';
import 'package:tikum/core/models/json.dart';

/// Answers each request with the next queued response and records it.
class FakeAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  final _responses = <(int, Object?)>[];
  Object? throwOnFetch;

  void reply(int status, [Object? body]) => _responses.add((status, body));

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final error = throwOnFetch;
    if (error != null) throw error;
    final (status, body) = _responses.removeAt(0);
    return ResponseBody.fromString(
      body == null ? '' : jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class FakeTokens implements AuthTokens {
  FakeTokens(this.accessToken, {this.refreshTo});

  @override
  String? accessToken;

  /// The token after a refresh; `null` makes the refresh fail.
  final String? refreshTo;
  int refreshes = 0;
  int signOuts = 0;

  @override
  Future<bool> refresh() async {
    refreshes++;
    if (refreshTo == null) return false;
    accessToken = refreshTo;
    return true;
  }

  @override
  Future<void> signOut() async => signOuts++;
}

void main() {
  late FakeAdapter adapter;
  late FakeTokens tokens;
  late ApiClient client;
  var profileRequired = 0;
  final suspensions = <DateTime>[];

  ApiClient clientWith(FakeTokens t) => ApiClient(
    apiUrl: 'http://10.0.2.2:3000',
    tokens: t,
    onProfileRequired: () => profileRequired++,
    onSuspended: suspensions.add,
    dio: Dio()..httpClientAdapter = adapter,
  );

  setUp(() {
    adapter = FakeAdapter();
    tokens = FakeTokens('token-1', refreshTo: 'token-2');
    client = clientWith(tokens);
    profileRequired = 0;
    suspensions.clear();
  });

  Future<TikumApiException> failure(Future<Object?> request) async {
    try {
      await request;
    } on TikumApiException catch (error) {
      return error;
    }
    fail('expected a TikumApiException');
  }

  test(
    'sends the request to /v1 with the bearer token, query and JSON body',
    () async {
      adapter.reply(200, {'id': 's1'});
      final json = await client.request(
        'POST',
        '/sessions/s1/join',
        query: {'lat': '-6.27'},
        body: {'note': 'hi'},
      );

      expect(json, {'id': 's1'});
      final sent = adapter.requests.single;
      expect(sent.method, 'POST');
      expect(
        sent.uri.toString(),
        'http://10.0.2.2:3000/v1/sessions/s1/join?lat=-6.27',
      );
      expect(sent.headers['Authorization'], 'Bearer token-1');
      expect(sent.data, {'note': 'hi'});
    },
  );

  test('sends no Authorization header without a session', () async {
    adapter.reply(200, {'status': 'ok'});
    await clientWith(FakeTokens(null)).request('GET', '/health');
    expect(
      adapter.requests.single.headers.containsKey('Authorization'),
      isFalse,
    );
  });

  test(
    'on 401 refreshes once and repeats the request with the new token',
    () async {
      adapter
        ..reply(401, {'code': 'UNAUTHENTICATED', 'message': 'expired'})
        ..reply(200, {'id': 'me'});

      expect(await client.request('GET', '/me'), {'id': 'me'});
      expect(tokens.refreshes, 1);
      expect(adapter.requests.map((r) => r.headers['Authorization']), [
        'Bearer token-1',
        'Bearer token-2',
      ]);
      expect(tokens.signOuts, 0);
    },
  );

  test('a second 401 signs out', () async {
    adapter
      ..reply(401, {'code': 'UNAUTHENTICATED', 'message': 'expired'})
      ..reply(401, {'code': 'UNAUTHENTICATED', 'message': 'revoked'});

    final error = await failure(client.request('GET', '/me'));
    expect(error.statusCode, 401);
    expect(error.code, 'UNAUTHENTICATED');
    expect(tokens.signOuts, 1);
  });

  test('a failed refresh signs out without repeating the request', () async {
    final stale = FakeTokens('token-1');
    adapter.reply(401, {'code': 'UNAUTHENTICATED', 'message': 'expired'});

    final error = await failure(clientWith(stale).request('GET', '/me'));
    expect(error.code, 'UNAUTHENTICATED');
    expect(adapter.requests, hasLength(1));
    expect(stale.signOuts, 1);
  });

  test('maps the error body to code and issues', () async {
    adapter.reply(400, {
      'code': 'VALIDATION_FAILED',
      'message': 'Invalid request',
      'issues': [
        {
          'path': ['address'],
          'code': 'too_small',
          'message': 'Required to publish',
        },
        {
          'path': ['participants', 0],
          'code': 'invalid_type',
        },
      ],
    });

    final error = await failure(client.request('POST', '/sessions'));
    expect(error.statusCode, 400);
    expect(error.code, 'VALIDATION_FAILED');
    expect(error.message, apiErrorCopy['VALIDATION_FAILED']);
    expect(error.detail, 'Invalid request');
    expect(error.issues.map((i) => i.path), [
      ['address'],
      ['participants', '0'],
    ]);
    expect(error.issues.map((i) => i.code), ['too_small', 'invalid_type']);
    expect(tokens.refreshes, 0);
  });

  test(
    'a code without copy shows the generic copy, never the API message',
    () async {
      adapter.reply(500, {'code': 'INTERNAL_ERROR', 'message': 'db exploded'});

      final error = await failure(client.request('GET', '/me'));
      expect(error.message, genericErrorMessage);
      expect(error.detail, 'db exploded');
    },
  );

  test('403 PROFILE_REQUIRED asks for onboarding', () async {
    adapter.reply(403, {'code': 'PROFILE_REQUIRED', 'message': 'no profile'});

    final error = await failure(client.request('GET', '/home'));
    expect(error.code, 'PROFILE_REQUIRED');
    expect(profileRequired, 1);
  });

  test('404 PROFILE_NOT_FOUND on GET /me asks for onboarding', () async {
    adapter.reply(404, {'code': 'PROFILE_NOT_FOUND', 'message': 'no profile'});

    final error = await failure(client.request('GET', '/me'));
    expect(error.code, 'PROFILE_NOT_FOUND');
    expect(profileRequired, 1);
  });

  test('403 ACCOUNT_SUSPENDED keeps suspended_until and reports it', () async {
    adapter.reply(403, {
      'statusCode': 403,
      'error': 'Forbidden',
      'code': 'ACCOUNT_SUSPENDED',
      'message': 'This account is suspended',
      'suspended_until': '2026-12-18T07:00:00.000Z',
    });

    final error = await failure(client.request('GET', '/me'));
    final until = DateTime.utc(2026, 12, 18, 7);
    expect(error.code, 'ACCOUNT_SUSPENDED');
    expect(error.suspendedUntil, until);
    expect(suspensions, [until]);
    expect(tokens.signOuts, 0);
  });

  test('a request without an answer is NETWORK_UNAVAILABLE', () async {
    adapter.throwOnFetch = DioException.connectionError(
      requestOptions: RequestOptions(path: '/me'),
      reason: 'refused',
    );

    final error = await failure(client.request('GET', '/me'));
    expect(error.statusCode, 0);
    expect(error.code, TikumApiException.networkUnavailable);
  });

  group('collections', () {
    test('asItems reads the items and nextCursorOf the cursor', () {
      final page = {
        'items': [
          {'id': 'a'},
          {'id': 'b'},
        ],
        'next_cursor': 'c2',
      };
      expect(asItems(page).map((i) => i['id']), ['a', 'b']);
      expect(nextCursorOf(page), 'c2');
      expect(nextCursorOf({'items': <Object>[], 'next_cursor': null}), isNull);
    });
  });
}
