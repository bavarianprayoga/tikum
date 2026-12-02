import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/api/tikum_api.dart';

import 'test_app.dart';

/// Records what the API would have been asked.
class RecordingTransport implements ApiTransport {
  final calls = <String>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    calls.add('$method $path');
    return {'from': 'api'};
  }
}

void main() {
  group('matchesRoute', () {
    const routes = {'GET /me', 'GET /sessions/:id', 'POST /sessions/:id/join'};

    test('matches the method, the literal segments and any parameter', () {
      expect(matchesRoute(routes, 'GET', '/me'), isTrue);
      expect(matchesRoute(routes, 'GET', '/sessions/s1'), isTrue);
      expect(matchesRoute(routes, 'POST', '/sessions/s1/join'), isTrue);
    });

    test('rejects another method, length or segment', () {
      expect(matchesRoute(routes, 'PATCH', '/me'), isFalse);
      expect(matchesRoute(routes, 'GET', '/sessions'), isFalse);
      expect(matchesRoute(routes, 'GET', '/sessions/s1/participants'), isFalse);
      expect(matchesRoute(routes, 'POST', '/sessions/s1/leave'), isFalse);
    });

    test('ignores the query string', () {
      expect(matchesRoute(routes, 'GET', '/me?fields=all'), isTrue);
    });
  });

  group('TikumApi', () {
    test(
      'sends live routes to the API and the rest to the sample backend',
      () async {
        final transport = RecordingTransport();
        final api = TikumApi(
          backend: fileBackedBackend(),
          live: transport,
          routes: {'GET /me'},
        );

        expect(await api.get('/me'), {'from': 'api'});
        final categories = await api.get('/categories');
        expect(categories, isA<List<Object?>>());
        expect(transport.calls, ['GET /me']);
      },
    );

    test(
      'answers everything from sample data without a live transport',
      () async {
        final api = TikumApi(
          backend: fileBackedBackend(),
          routes: {'GET /categories'},
        );
        expect(await api.get('/categories'), isA<List<Object?>>());
      },
    );
  });
}
