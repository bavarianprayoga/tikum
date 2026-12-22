import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/api/tikum_api.dart';
import 'package:tikum/core/clock.dart';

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

    test('liveRoutes has both device-token routes', () {
      expect(matchesRoute(liveRoutes, 'PUT', '/me/device-token'), isTrue);
      expect(
        matchesRoute(
          liveRoutes,
          'DELETE',
          '/me/device-token/${Uri.encodeComponent('abc:APA91b-x_y')}',
        ),
        isTrue,
      );
      expect(matchesRoute(liveRoutes, 'DELETE', '/me/device-token'), isFalse);
    });

    test('liveRoutes has the reaction and Delete for me routes', () {
      const message = '/chats/c1/messages/m1';
      expect(matchesRoute(liveRoutes, 'PUT', '$message/reaction'), isTrue);
      expect(matchesRoute(liveRoutes, 'DELETE', '$message/reaction'), isTrue);
      expect(matchesRoute(liveRoutes, 'POST', '$message/hide'), isTrue);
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
        expect(categories, isA<Map<String, Object?>>());
        expect(transport.calls, ['GET /me']);
      },
    );

    // BB-04-01: building the live client used to pin "now" to the sample
    // data's 14 Nov 2025. flutter_test_config.dart pins the sample clock for
    // every test, so this one puts the device clock back, as main() leaves
    // it in live mode.
    test('live mode follows the device clock', () {
      final sampleClock = tikumClock;
      addTearDown(() => tikumClock = sampleClock);
      tikumClock = () => DateTime.now().toUtc();
      final container = ProviderContainer(
        overrides: [
          apiTransportProvider.overrideWithValue(RecordingTransport()),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(apiProvider).live, isA<RecordingTransport>());
      expect(
        tikumNow().difference(DateTime.now().toUtc()).abs(),
        lessThan(const Duration(minutes: 1)),
      );
    });
  });
}
