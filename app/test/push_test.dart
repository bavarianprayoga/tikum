import 'dart:async' show Completer;

import 'package:firebase_messaging/firebase_messaging.dart'
    show FirebaseMessaging;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/api/push.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/clock.dart';
import 'package:tikum/core/providers.dart';

import 'auth_state_test.dart' show FakeGateway;
import 'test_app.dart';

/// FCM with one token, which it gives once [ready] completes.
class _Messaging extends Fake implements FirebaseMessaging {
  _Messaging([this.ready]);

  final Future<void>? ready;

  @override
  Stream<String> get onTokenRefresh => const Stream.empty();

  @override
  Future<String?> getToken({
    String? vapidKey,
    dynamic serviceWorkerScriptPath,
  }) async {
    await ready;
    return 'token';
  }

  int retired = 0;

  @override
  Future<void> deleteToken() async => retired++;

  @override
  Future<Null> getInitialMessage() async => null;
}

/// Records the device-token requests as the API gets them. A PUT waits for
/// [held] first, and fails while [down].
class _TokenApi implements ApiTransport {
  _TokenApi(this._backend);

  final SampleBackend _backend;
  final methods = <String>[];
  Future<void>? held;
  bool down = false;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (!path.startsWith('/me/device-token')) {
      return _backend.handle(method, path, query: query, body: body);
    }
    if (method == 'PUT') {
      await held;
      if (down) throw const TikumApiException(0, connectionErrorMessage);
    }
    methods.add(method);
    return null;
  }
}

/// A signed-in [FcmPushService] on [messaging] and [api].
Future<PushService> _service(
  _Messaging messaging,
  _TokenApi api, [
  FakeGateway? gateway,
]) async {
  final container = ProviderContainer(
    overrides: [
      apiProvider.overrideWithValue(
        TikumApi(backend: fileBackedBackend(), live: api),
      ),
      authProvider.overrideWith(
        () => AuthNotifier(const Ready(sampleUserId), gateway),
      ),
      pushServiceProvider.overrideWith(
        (ref) => FcmPushService(ref, messaging: messaging),
      ),
    ],
  );
  addTearDown(container.dispose);
  final push = container.read(pushServiceProvider)!;
  // Onboarding has asked, so start doesn't.
  await push.askPermissionInOnboarding(ask: false);
  return push;
}

Future<void> _start(PushService push) => push.start(open: (_) {}, show: (_) {});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the device token', () {
    // The app starts push again each time it comes back.
    test('is registered on the next start when it failed', () async {
      final api = _TokenApi(fileBackedBackend())..down = true;
      final push = await _service(_Messaging(), api);
      await _start(push);
      expect(api.methods, isEmpty);

      api.down = false;
      await _start(push);
      expect(api.methods, ['PUT']);
      await _start(push);
      expect(api.methods, ['PUT']);
    });

    test("isn't registered after a sign-out during the start", () async {
      final ready = Completer<void>();
      final api = _TokenApi(fileBackedBackend());
      final push = await _service(_Messaging(ready.future), api);
      final started = _start(push);
      await pumpEventQueue();
      final stopped = push.stop();
      ready.complete();
      await Future.wait([started, stopped]);

      expect(api.methods, ['DELETE']);
    });

    test('is deleted after a registration under way', () async {
      final sent = Completer<void>();
      final api = _TokenApi(fileBackedBackend())..held = sent.future;
      final push = await _service(_Messaging(), api);
      final started = _start(push);
      await pumpEventQueue();
      final stopped = push.stop();
      await pumpEventQueue();
      sent.complete();
      await Future.wait([started, stopped]);

      expect(api.methods, ['PUT', 'DELETE']);
    });

    // The API would take the DELETE for the other account's, and the last
    // one's pushes would still come.
    for (final (whose, id, methods, retired) in [
      ("someone else's is retired at FCM", 'u-next', ['PUT'], 1),
      ('my own is deleted at the API', sampleUserId, ['PUT', 'DELETE'], 0),
    ]) {
      test('after a reset link of $whose', () async {
        final messaging = _Messaging();
        final api = _TokenApi(fileBackedBackend());
        final gateway = FakeGateway()..userId = sampleUserId;
        final push = await _service(messaging, api, gateway);
        await _start(push);

        gateway.userId = id;
        gateway.recovery.add(null);
        await pumpEventQueue();
        await push.stop();

        expect(api.methods, methods);
        expect(messaging.retired, retired);
      });
    }
  });

  group('pushRoute', () {
    test('a message opens its chat', () {
      expect(
        pushRoute({'type': 'message', 'chat_room_id': 'r1', 'message_id': 'm'}),
        '/chat/r1',
      );
      expect(pushRoute({'type': 'message'}), isNull);
    });

    test('friend pushes open the Friends tab of Notifications', () {
      expect(
        pushRoute({'type': 'friend_request', 'user_id': 'u1'}),
        '/notifications?tab=friends',
      );
      expect(
        pushRoute({'type': 'friend_accepted'}),
        '/notifications?tab=friends',
      );
    });

    test('the attendance reminder opens Mark attendance for 48 hours', () {
      final end = tikumNow().subtract(const Duration(hours: 1));
      String? route(DateTime end) => pushRoute({
        'type': 'session_reminder',
        'session_id': 's1',
        'session_end_time': end.toIso8601String(),
      });
      expect(route(end), '/session/s1/attendance');
      // On a phone whose clock is behind the server's.
      expect(
        route(tikumNow().add(const Duration(minutes: 5))),
        '/session/s1/attendance',
      );
      expect(route(end.subtract(const Duration(hours: 48))), '/session/s1');
    });

    test('anything else with a session_id opens the session', () {
      expect(
        pushRoute({'type': 'request_approved', 'session_id': 's1'}),
        '/session/s1',
      );
      expect(
        pushRoute({'type': 'reminder_start', 'session_id': 's2'}),
        '/session/s2',
      );
      expect(pushRoute({'type': 'system'}), isNull);
      expect(pushRoute({}), isNull);
    });
  });
}
