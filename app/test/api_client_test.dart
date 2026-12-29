import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/api/api_client.dart';
import 'package:tikum/core/api/tikum_api.dart';

/// Answers each request with the next queued response and records it.
class FakeAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  final _responses = <(int, Object?)>[];
  Object? throwOnFetch;

  /// Runs while a request is on its way.
  void Function()? onFetch;

  void reply(int status, [Object? body]) => _responses.add((status, body));

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    onFetch?.call();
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
  String? userId = 'u-first';

  @override
  String? accessToken;

  /// Runs while a refresh is on its way.
  void Function()? onRefresh;

  /// The first account signed out, and the next one signed in.
  void switchAccount() {
    userId = 'u-next';
    accessToken = 'token-next';
  }

  /// The token after a refresh; `null` makes the refresh fail.
  final String? refreshTo;
  int refreshes = 0;
  int signOuts = 0;

  @override
  Future<bool> refresh() async {
    refreshes++;
    if (refreshTo == null) return false;
    accessToken = refreshTo;
    onRefresh?.call();
    return true;
  }

  @override
  Future<void> signOut() async => signOuts++;
}

/// Keeps the [HttpClient] that the code under test makes.
class RecordingHttpOverrides extends HttpOverrides {
  final clients = <HttpClient>[];

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    clients.add(client);
    return client;
  }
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

  // The request is the first account's: it never goes out with the next
  // one's token, and its 401 says nothing about their session.
  for (final (moment, sent, arrange) in <(String, int, void Function())>[
    ('before the 401', 1, () => adapter.onFetch = () => tokens.switchAccount()),
    (
      'during the refresh',
      1,
      () => tokens.onRefresh = () => tokens.switchAccount(),
    ),
    (
      'before the second 401',
      2,
      () => adapter.onFetch = () {
        if (adapter.requests.length == 2) tokens.switchAccount();
      },
    ),
  ]) {
    test('another account that signed in $moment is left alone', () async {
      adapter
        ..reply(401, {'code': 'UNAUTHENTICATED', 'message': 'revoked'})
        ..reply(401, {'code': 'UNAUTHENTICATED', 'message': 'revoked'});
      arrange();

      final error = await failure(client.request('POST', '/sessions/s1/join'));
      expect(error.code, 'UNAUTHENTICATED');
      expect(adapter.requests, hasLength(sent));
      expect(
        adapter.requests.map((r) => r.headers['Authorization']),
        isNot(contains('Bearer token-next')),
      );
      expect(tokens.signOuts, 0);
    });
  }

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

  // Edit session names these in its dialog (sessions.md § Published sessions).
  test('reads the fields that need a new session', () async {
    adapter.reply(409, {
      'code': 'IMPORTANT_CHANGE',
      'message': 'These changes create a new session.',
      'important_fields': ['place_name', 'area_id'],
    });

    final error = await failure(client.request('PATCH', '/sessions/s1'));
    expect(error.importantFields, ['place_name', 'area_id']);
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

  group('connections', () {
    late HttpServer server;
    late HttpClient http;
    late ApiClient live;
    late Completer<void> slowAnswer;

    /// The client's port of each request: the same one is the same connection.
    late List<int> ports;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      ports = [];
      slowAnswer = Completer();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        ports.add(request.connectionInfo!.remotePort);
        if (request.uri.path == '/v1/slow') await slowAnswer.future;
        request.response
          ..headers.contentType = ContentType.json
          ..write('{"status":"ok"}');
        await request.response.close();
      });
      final overrides = RecordingHttpOverrides();
      live = HttpOverrides.runWithHttpOverrides(
        () => ApiClient(
          apiUrl: 'http://${server.address.address}:${server.port}',
          tokens: tokens,
        ),
        overrides,
      );
      http = overrides.clients.single;
      final lifecycle = live.closeWhileHidden();
      addTearDown(() async {
        lifecycle.dispose();
        http.close(force: true);
        await server.close(force: true);
      });
    });

    void lifecycle(List<AppLifecycleState> states) => states.forEach(
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged,
    );
    void hide() =>
        lifecycle([AppLifecycleState.inactive, AppLifecycleState.hidden]);
    void show() =>
        lifecycle([AppLifecycleState.inactive, AppLifecycleState.resumed]);

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(done(), isTrue);
    }

    bool allClosed() => server.connectionsInfo().total == 0;

    test('stay open for a minute between requests', () async {
      expect(await live.request('GET', '/health'), {'status': 'ok'});
      expect(http.idleTimeout, const Duration(seconds: 60));
      expect(http.connectionTimeout, const Duration(seconds: 10));
    });

    test('close when the app is hidden, and stay open again after', () async {
      await live.request('GET', '/health');
      hide();
      await until(allClosed);

      show();
      await live.request('GET', '/health');
      await live.request('GET', '/health');
      expect(ports.toSet(), hasLength(2));
      expect(ports[2], ports[1]);
      expect(http.idleTimeout, const Duration(seconds: 60));
    });

    test('a request on its way while the app hides gets its answer', () async {
      final answer = live.request('GET', '/slow');
      await until(() => ports.isNotEmpty);
      hide();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      slowAnswer.complete();

      expect(await answer, {'status': 'ok'});
      await until(allClosed);
      show();
    });
  });
}
