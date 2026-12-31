import 'dart:async' show Completer;
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart'
    show FirebaseMessaging, RemoteMessage;
// ignore: depend_on_referenced_packages
import 'package:firebase_messaging_platform_interface/firebase_messaging_platform_interface.dart'
    show FirebaseMessagingPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/api/push.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/clock.dart';
import 'package:tikum/core/local_store.dart';
import 'package:tikum/core/providers.dart';

import 'auth_state_test.dart' show FakeGateway;
import 'chat_server.dart' show MemoryStore;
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

  /// The push that launched the app. The plugin can give it twice: from
  /// memory, then from the activity's intent.
  RemoteMessage? launching;

  @override
  Future<RemoteMessage?> getInitialMessage() async => launching;
}

/// Records the device-token requests as the API gets them. A PUT waits for
/// [held] first, and fails while [down]. GET /me runs [me] first, which can
/// wait or throw.
class _TokenApi implements ApiTransport {
  _TokenApi(this._backend);

  final SampleBackend _backend;
  final methods = <String>[];
  Future<void>? held;
  bool down = false;
  Future<void> Function()? me;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (path == '/me') await me?.call();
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

/// The container of each service, to reload Me as main.dart does.
final _containers = Expando<ProviderContainer>();

/// A signed-in [FcmPushService] on [messaging] and [api], with [store] for
/// the device copies.
Future<PushService> _service(
  _Messaging messaging,
  _TokenApi api, {
  FakeGateway? gateway,
  LocalStore? store,
  AuthState auth = const Ready(sampleUserId),
}) async {
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      localStoreProvider.overrideWithValue(store),
      apiProvider.overrideWithValue(
        TikumApi(backend: fileBackedBackend(), live: api),
      ),
      authProvider.overrideWith(() => AuthNotifier(auth, gateway)),
      pushServiceProvider.overrideWith(
        (ref) => FcmPushService(ref, messaging: messaging),
      ),
    ],
  );
  addTearDown(container.dispose);
  final push = container.read(pushServiceProvider)!;
  // As signing out does: it stops listening to taps.
  addTearDown(push.stop);
  _containers[push] = container;
  // Onboarding has asked, so start doesn't.
  await push.askPermissionInOnboarding(ask: false);
  return push;
}

Future<void> _start(PushService push, [void Function(String)? open]) =>
    push.start(open: open ?? (_) {}, show: (_) {});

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
        final push = await _service(messaging, api, gateway: gateway);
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

  group('a tapped push', () {
    late Directory root;
    late _TokenApi api;
    late _Messaging messaging;
    late List<String> opened;
    var pushes = 0;

    /// A push about session [id]. Each has its own id, as FCM gives it.
    RemoteMessage about(String id) => RemoteMessage(
      messageId: 'push-${pushes++}',
      data: {'type': 'request_approved', 'session_id': id},
    );

    /// The plugin's event for a tap while the app runs. It keeps the push
    /// for getInitialMessage too.
    Future<void> tap(RemoteMessage message) {
      messaging.launching = message;
      FirebaseMessagingPlatform.onMessageOpenedApp.add(message);
      return pumpEventQueue();
    }

    /// A store with a device copy of Me.
    Future<LocalStore> keptMe() async {
      final store = LocalStore(root, sampleUserId);
      await store.write('me', await fileBackedBackend().handle('GET', '/me'));
      return store;
    }

    Future<void> offline() async =>
        throw const TikumApiException(0, connectionErrorMessage);

    setUp(() {
      FcmPushService.initialHandled = false;
      root = Directory.systemTemp.createTempSync('tikum_push');
      api = _TokenApi(fileBackedBackend());
      messaging = _Messaging()..launching = about('s1');
      opened = [];
    });
    tearDown(() => root.deleteSync(recursive: true));

    test('opens before the token is there and registered', () async {
      final ready = Completer<void>();
      messaging = _Messaging(ready.future)..launching = about('s1');
      final push = await _service(messaging, api);
      final started = _start(push, opened.add);
      await pumpEventQueue();
      expect(opened, ['/session/s1']);
      expect(api.methods, isEmpty);

      ready.complete();
      await started;
      expect(api.methods, ['PUT']);
      expect(opened, ['/session/s1']);
    });

    test('opens on the device copy of Me, before its answer', () async {
      final answer = Completer<void>();
      api.me = () => answer.future;
      final push = await _service(messaging, api, store: await keptMe());
      final shown = Completer<String>();
      final started = _start(push, (location) {
        opened.add(location);
        if (!shown.isCompleted) shown.complete(location);
      });
      await shown.future.timeout(const Duration(seconds: 5));
      expect(api.methods, isEmpty);

      answer.complete();
      await started;
      expect(opened, ['/session/s1']);
      expect(api.methods, ['PUT']);
    });

    test('waits for Me without a copy', () async {
      final answer = Completer<void>();
      api.me = () => answer.future;
      final push = await _service(messaging, api);
      final started = _start(push, opened.add);
      await pumpEventQueue();
      expect(opened, isEmpty);

      answer.complete();
      await started;
      expect(opened, ['/session/s1']);
    });

    test('opens once on the next start after Me failed', () async {
      api.me = offline;
      final push = await _service(messaging, api);
      await _start(push, opened.add);
      expect(opened, isEmpty);

      api.me = null;
      final container = _containers[push]!..invalidate(meProvider);
      await container.read(meProvider.future);
      await _start(push, opened.add);
      await _start(push, opened.add);
      await pumpEventQueue();
      expect(opened, ['/session/s1']);

      // Listened to once, also after the start that gave up.
      await tap(about('s2'));
      expect(opened, ['/session/s1', '/session/s2']);
    });

    // The plugin drops the event then, and keeps the push.
    test('opens when tapped between a failed start and the next', () async {
      api.me = offline;
      final push = await _service(messaging, api, store: await keptMe());
      await _start(push, opened.add);
      expect(opened, ['/session/s1']);

      await tap(about('s2'));
      expect(opened, ['/session/s1']);
      await _start(push, opened.add);
      await pumpEventQueue();
      expect(opened, ['/session/s1', '/session/s2']);
    });

    test('opens once when tapped while Me loads', () async {
      final answer = Completer<void>();
      api.me = () => answer.future;
      messaging.launching = null;
      final push = await _service(messaging, api);
      final started = _start(push, opened.add);
      await tap(about('s2'));
      expect(opened, isEmpty);

      answer.complete();
      await started;
      await pumpEventQueue();
      expect(opened, ['/session/s2']);
    });

    test('never opens after a sign-out while Me loads', () async {
      final answer = Completer<void>();
      api.me = () => answer.future;
      final push = await _service(messaging, api);
      final started = _start(push, opened.add);
      await pumpEventQueue();
      await push.stop();
      answer.complete();
      await started;
      await _start(push, opened.add);
      await pumpEventQueue();
      expect(opened, isEmpty);
    });

    test("doesn't open without a profile", () async {
      api.me = () async => throw const TikumApiException(
        403,
        'Finish setting up your profile first',
        code: 'PROFILE_REQUIRED',
      );
      final push = await _service(messaging, api);
      await _start(push, opened.add);
      await pumpEventQueue();
      expect(opened, isEmpty);
    });

    // Its device copy of Me is still there.
    test("doesn't open for a suspended account", () async {
      api.me = () async => throw const TikumApiException(
        403,
        'Your account is suspended',
        code: 'ACCOUNT_SUSPENDED',
      );
      final push = await _service(
        messaging,
        api,
        store: await keptMe(),
        auth: Suspended(sampleUserId, tikumNow().add(const Duration(days: 1))),
      );
      await _start(push, opened.add);
      await pumpEventQueue();
      expect(opened, isEmpty);
    });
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

  group('the note of the last registration', () {
    late _Phone phone;
    late _NotedApi api;
    late MemoryStore store;

    setUp(() {
      phone = _Phone();
      api = _NotedApi(fileBackedBackend());
      store = MemoryStore();
      debugTikumNowOverride = SampleBackend.sampleNow;
    });
    tearDown(() => debugTikumNowOverride = null);

    void wait(Duration time) => debugTikumNowOverride = tikumNow().add(time);

    /// The app in a new process, which has only what [kept] kept.
    Future<ProviderContainer> open([LocalStore? kept]) async {
      final userId = kept?.userId ?? sampleUserId;
      final container = ProviderContainer(
        overrides: [
          localStoreProvider.overrideWithValue(kept),
          apiProvider.overrideWithValue(
            TikumApi(backend: fileBackedBackend(), live: api),
          ),
          authProvider.overrideWith(
            () => AuthNotifier(Ready(userId), FakeGateway()..userId = userId),
          ),
          pushServiceProvider.overrideWith(
            (ref) => FcmPushService(ref, messaging: phone),
          ),
        ],
      );
      addTearDown(container.dispose);
      final push = container.read(pushServiceProvider)!;
      // Or it would listen to the taps of later tests.
      addTearDown(push.stop);
      await push.askPermissionInOnboarding(ask: false);
      await _start(push);
      return container;
    }

    test('sends the same token once a day', () async {
      await open(store);
      await open(store);
      wait(const Duration(hours: 23, minutes: 59));
      await open(store);
      expect(api.methods, ['PUT']);

      wait(const Duration(minutes: 1));
      await open(store);
      expect(api.methods, ['PUT', 'PUT']);
      await open(store);
      expect(api.methods, ['PUT', 'PUT']);
    });

    for (final (what, change) in <(String, void Function())>[
      ('for another token', () => phone.token = 'other'),
      ('when the clock was set back', () => wait(const Duration(hours: -1))),
      for (final note in <Object?>[
        null,
        'token',
        {'token': 'token'},
        {'token': 'token', 'at': 'today'},
      ])
        ('on the note $note', () => store.kept['device_token'] = note),
    ]) {
      test('sends the token $what', () async {
        await open(store);
        change();
        await open(store);
        expect(api.methods, ['PUT', 'PUT']);
      });
    }

    test('sends the token when the last time failed', () async {
      api.down = true;
      await open(store);
      expect(store.kept, isNot(contains('device_token')));

      api.down = false;
      await open(store);
      expect(api.methods, ['PUT']);
    });

    test('sends the token on every start without a store', () async {
      await open();
      await open();
      expect(api.methods, ['PUT', 'PUT']);
    });

    test('sends a token FCM refreshed', () async {
      await open(store);
      phone.onTokenRefresh = Stream.value('token');
      await open(store);
      await pumpEventQueue();
      expect(api.methods, ['PUT', 'PUT']);
    });

    // The process can live for days after a start that sent nothing.
    test('sends the token on coming back after a day', () async {
      await open(store);
      final push = (await open(store)).read(pushServiceProvider)!;
      await _start(push);
      expect(api.methods, ['PUT']);

      wait(const Duration(days: 1));
      await _start(push);
      await _start(push);
      expect(api.methods, ['PUT', 'PUT']);
    });

    // The API gives a token to the last account that registered it.
    test('sends the token again after another account had it', () async {
      final root = Directory.systemTemp.createTempSync('tikum_push');
      addTearDown(() => root.deleteSync(recursive: true));
      Future<void> openAs(String userId) async {
        final store = LocalStore(root, userId);
        await open(store);
        await store.close();
      }

      await openAs(sampleUserId);
      await openAs(sampleUserId);
      expect(api.methods, ['PUT']);

      await openAs('u-next');
      await openAs(sampleUserId);
      expect(api.methods, ['PUT', 'PUT', 'PUT']);
    });

    // A suspension deletes the account's tokens at the API.
    test('is gone once suspended', () async {
      final container = await open(store);
      expect(store.kept, contains('device_token'));
      container
          .read(authProvider.notifier)
          .suspend(tikumNow().add(const Duration(days: 1)));
      // As main.dart does on a new sign-in state.
      await _start(container.read(pushServiceProvider)!);
      expect(store.kept, isNot(contains('device_token')));

      await open(store);
      expect(api.methods, ['PUT', 'PUT']);
    });

    // Another phone's password change may have deleted this one's token.
    test('is gone after a password change', () async {
      final container = await open(store);
      final push = container.read(pushServiceProvider)!;
      expect(await push.tokenToKeep(), 'token');
      expect(store.kept, isNot(contains('device_token')));

      await _start(push);
      await _start(push);
      expect(api.methods, ['PUT', 'PUT']);
    });

    // My own reset link keeps the store, and the app can close before a
    // sign-out empties it.
    test('is gone before the token is deleted', () async {
      final container = await open(store);
      Object? noted;
      api.onDelete = () => noted = store.kept['device_token'];
      expect(store.kept, contains('device_token'));
      final push = container.read(pushServiceProvider)!;
      await push.stop();
      expect(api.methods, ['PUT', 'DELETE']);
      expect(noted, isNull);

      await _start(push);
      await open(store);
      expect(api.methods, ['PUT', 'DELETE', 'PUT', 'PUT']);
    });
  });
}

/// FCM on a phone whose token can change.
class _Phone extends _Messaging {
  String token = 'token';

  @override
  Stream<String> onTokenRefresh = const Stream.empty();

  @override
  Future<String?> getToken({
    String? vapidKey,
    dynamic serviceWorkerScriptPath,
  }) async => token;
}

/// Calls [onDelete] as a DELETE arrives.
class _NotedApi extends _TokenApi {
  _NotedApi(super.backend);

  void Function()? onDelete;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) {
    if (method == 'DELETE') onDelete?.call();
    return super.request(method, path, query: query, body: body);
  }
}
