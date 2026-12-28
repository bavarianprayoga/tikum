import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_state.dart' show Ready, authProvider;
import '../clock.dart';
import '../local_store.dart';
import '../models/json.dart';
import '../models/session_summary.dart' show attendanceWindow;
import '../permission_turn.dart';
import '../providers.dart' show localStoreProvider, meProvider;
import 'tikum_api.dart';

/// Whether this build can receive push: Android only for now. Web push
/// needs a VAPID key and `firebase-messaging-sw.js`, which the repo doesn't
/// have yet.
bool get pushSupported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// A push that arrived while the app is open, or was tapped: the
/// `notification` block and the string `data` map (notifications.md § Push).
class PushMessage {
  const PushMessage({this.title, this.body, this.data = const {}});

  final String? title;
  final String? body;
  final Map<String, Object?> data;
}

/// Where a tapped push opens (architecture.md § Push notifications, Taps):
/// `message` -> its chat, `friend_request`/`friend_accepted` -> the
/// Friends tab of Notifications, the host's attendance reminder (the only one
/// with a `session_end_time`) -> Mark attendance while that's open, anything
/// else with a `session_id` -> that session. Null when the data names nothing
/// to open.
String? pushRoute(Map<String, Object?> data) {
  String? value(String key) {
    final v = data[key];
    return v is String && v.isNotEmpty ? v : null;
  }

  final type = value('type');
  if (type == 'message') {
    final room = value('chat_room_id');
    return room == null ? null : '/chat/$room';
  }
  if (type == 'friend_request' || type == 'friend_accepted') {
    return '/notifications?tab=friends';
  }
  final session = value('session_id');
  if (session == null) return null;
  final end = parseTimeOrNull(value('session_end_time'));
  // Sent once the session ended, so a phone whose clock is behind still
  // opens Mark attendance.
  final attendance =
      end != null && !tikumNow().isAfter(end.add(attendanceWindow));
  return attendance ? '/session/$session/attendance' : '/session/$session';
}

/// Push notifications (architecture.md § Push notifications): permission,
/// the device token (me.md § PUT/DELETE /me/device-token), foreground
/// messages and taps.
abstract interface class PushService {
  /// Once the user has a profile: asks for permission, registers the token
  /// and listens. [open] goes to an in-app location (a tapped push);
  /// [show] gets a push that arrived in the foreground. Calling it again
  /// while started only registers the token if that failed before or its
  /// last registration is a day old by now.
  Future<void> start({
    required void Function(String location) open,
    required void Function(PushMessage message) show,
  });

  /// Before sign-out: unregisters the token and stops listening. Never
  /// throws, so it can't block signing out.
  Future<void> stop();

  /// After a password change, which leaves the account's push only on this
  /// phone (me.md § POST /me/password-changed): its token, null without one.
  /// The next [start] registers it again, as the API may not have it. Never
  /// throws.
  Future<String?> tokenToKeep();

  /// Whether Android lets Tikum show notifications already: always below
  /// Android 13, where the permission comes with the install. Onboarding
  /// leaves out its Notifications step then. Never throws.
  Future<bool> notificationsAllowed();

  /// Onboarding's Notifications step: with [ask] asks for the permission
  /// now and returns whether it was granted. Either way [start] doesn't ask
  /// again in this app run, so a skip or a denial isn't followed by a
  /// second dialog on Home. Never throws.
  Future<bool> askPermissionInOnboarding({required bool ask});
}

/// Set when the app runs against the API on Android (main.dart); null on
/// sample data, on web and in tests.
final pushServiceProvider = Provider<PushService?>((ref) => null);

/// [PushService] on `firebase_messaging`. Background and killed-app
/// notifications are shown by Android from the `notification` block.
class FcmPushService implements PushService {
  FcmPushService(this._ref, {FirebaseMessaging? messaging})
    : _given = messaging;

  final Ref _ref;

  /// A fake in tests; without it Firebase's own, read only when it's used.
  final FirebaseMessaging? _given;
  final _subscriptions = <StreamSubscription<Object?>>[];
  bool _started = false;

  /// The account the token is registered for.
  String? _userId;

  // Once per app run, so the scope [TikumRoot] starts after a sign-out
  // (a new service) doesn't open the launching push again or ask again.
  @visibleForTesting
  static bool initialHandled = false;

  /// The ids of the tapped pushes so far: the plugin can give one again
  /// (as an event, from memory and from the activity's intent).
  static final _tappedIds = <String?>{};

  /// A tapped push that waits for Me. A [start] that gave up leaves it to
  /// the next one.
  RemoteMessage? _tapped;

  /// Set once onboarding's Notifications step has asked (or was skipped).
  static bool _permissionAsked = false;
  String? _token;

  /// Whether this run hasn't registered the token, as that failed or it was
  /// [_noted]: the next [start] looks again.
  bool _due = false;

  /// The note of the last registration, `{token, at}`, in the account's
  /// [LocalStore].
  static const _noteKey = 'device_token';

  /// Whether [stop] ran. This service keeps no note from then on, so a
  /// DELETE that reaches the API late can't leave one behind.
  bool _stopped = false;

  LocalStore? get _notes => _stopped ? null : _ref.read(localStoreProvider);

  /// The last registration, for [stop] to wait for. Never fails.
  Future<void> _registering = Future.value();

  FirebaseMessaging get _messaging => _given ?? FirebaseMessaging.instance;

  // getToken / onTokenRefresh are deprecated in favour of register() /
  // onRegistered, which yield a Firebase Installation ID for FCM's direct
  // send. The API sends to the registration token with the Admin SDK
  // (me.md § PUT /me/device-token), so the token calls stay until the API
  // moves too.

  @override
  Future<void> start({
    required void Function(String location) open,
    required void Function(PushMessage message) show,
  }) async {
    // Suspending the account deleted its tokens at the API.
    if (_ref.read(authProvider).suspended) {
      unawaited(_notes?.delete(_noteKey));
    }
    if (_started) {
      if (_due) await _registerToken();
      return;
    }
    _started = true;
    _userId = _ref.read(authProvider).userId;
    // Signed in again: this run registers whichever token FCM has now.
    _retireRetry?.cancel();
    // A tapped push opens once Me shows a profile; its device copy will do.
    void openTapped([RemoteMessage? tapped]) {
      if (tapped != null && _tappedIds.add(tapped.messageId) && _started) {
        _tapped = tapped;
      }
      final message = _tapped;
      if (message == null ||
          _ref.read(authProvider) is! Ready ||
          !_ref.container.read(meProvider).hasValue) {
        return;
      }
      _tapped = null;
      final route = pushRoute(message.data);
      if (route != null) open(route);
    }

    // Before Me answers: the plugin drops a tap nobody listens to.
    final taps = FirebaseMessaging.onMessageOpenedApp.listen(openTapped);
    _subscriptions.add(taps);
    final launched = initialHandled
        ? null
        : _messaging.getInitialMessage().then(openTapped, onError: (_) {});
    // Listened to, as Riverpod retries a failed load only then (readAnswer).
    // By the container: what a provider nobody listens to listens to is
    // paused.
    final me = _ref.container.listen(meProvider, (_, _) => openTapped());
    try {
      // No profile yet (PROFILE_REQUIRED): onboarding first, then start
      // runs again (and on resume, main.dart).
      await _ref.container.read(meProvider.future);
    } on Object catch (_) {
      await launched;
      _subscriptions.remove(taps);
      await taps.cancel();
      _started = false;
      return;
    } finally {
      me.close();
    }
    if (!_started) return;
    initialHandled = true;
    openTapped();

    _subscriptions.addAll([
      // ignore: deprecated_member_use
      _messaging.onTokenRefresh.listen(_register),
      FirebaseMessaging.onMessage.listen(
        (message) => show(
          PushMessage(
            title: message.notification?.title,
            body: message.notification?.body,
            data: message.data,
          ),
        ),
      ),
    ]);
    try {
      // Onboarding asks on its Notifications step; an account made before
      // that step is asked here, after any open location dialog.
      if (!_permissionAsked) {
        await inPermissionTurn(_messaging.requestPermission);
      }
    } on Object catch (_) {
      // No Play services: the app works without push.
    }
    await _registerToken();
  }

  @override
  Future<String?> tokenToKeep() async {
    _due = true;
    try {
      await _notes?.delete(_noteKey);
      return _token ??
          // ignore: deprecated_member_use
          await _messaging.getToken().timeout(const Duration(seconds: 5));
    } on Object catch (_) {
      // No connection or no Play services.
      return null;
    }
  }

  @override
  Future<bool> notificationsAllowed() async {
    try {
      final settings = await _messaging.getNotificationSettings();
      return settings.authorizationStatus == AuthorizationStatus.authorized;
    } on Object catch (_) {
      return false;
    }
  }

  @override
  Future<bool> askPermissionInOnboarding({required bool ask}) async {
    _permissionAsked = true;
    if (!ask) return false;
    try {
      final settings = await inPermissionTurn(_messaging.requestPermission);
      return settings.authorizationStatus == AuthorizationStatus.authorized;
    } on Object catch (_) {
      // No Play services: the app works without push.
      return false;
    }
  }

  /// Registers the token FCM has now, unless it's [_noted] or the user
  /// signed out meanwhile.
  Future<void> _registerToken() async {
    try {
      // ignore: deprecated_member_use
      final token = await _messaging.getToken();
      if (token == null) return;
      final noted = await _noted(token);
      if (!_started) return;
      if (noted) {
        _token = token;
        _due = true;
      } else {
        await _register(token);
      }
    } on Object catch (_) {
      // No connection or no Play services.
      _due = true;
    }
  }

  /// Whether the account registered [token] less than a day ago. A note from
  /// the future (the clock was set back) doesn't count.
  Future<bool> _noted(String token) async {
    final note = await _notes?.read(_noteKey);
    if (note is! Map || note['token'] != token) return false;
    final at = DateTime.tryParse('${note['at']}');
    if (at == null) return false;
    final age = tikumNow().difference(at);
    return !age.isNegative && age < const Duration(days: 1);
  }

  Future<void> _register(String token) {
    _token = token;
    return _registering = _send(token);
  }

  /// PUT /me/device-token {token}, noted once the API has it.
  Future<void> _send(String token) async {
    final at = tikumNow().toIso8601String();
    try {
      await _ref
          .read(apiProvider)
          .put('/me/device-token', body: {'token': token});
      _due = false;
      await _notes?.write(_noteKey, {'token': token, 'at': at});
    } on Object catch (_) {
      _due = true;
    }
  }

  @override
  Future<void> stop() async {
    // Another account doesn't open it.
    _tapped = null;
    if (!_started) return;
    _started = false;
    final subscriptions = [..._subscriptions];
    _subscriptions.clear();
    _stopped = true;
    try {
      // First: my own reset link keeps the store, and the app can close
      // before a sign-out empties it.
      await _ref.read(localStoreProvider)?.delete(_noteKey);
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
      // The account is gone already (its session ended, or a reset link
      // signed in another): nothing to tell the API with, so the token is
      // retired at FCM.
      if (_ref.read(authProvider).userId != _userId) {
        _token = null;
        await _retireToken();
        return;
      }
      // A registration under way would reach the API after the DELETE.
      await _registering.timeout(const Duration(seconds: 5));
      // ignore: deprecated_member_use
      final token = _token ?? await _messaging.getToken();
      _token = null;
      if (token == null) return;
      await _ref
          .read(apiProvider)
          .delete('/me/device-token/${Uri.encodeComponent(token)}')
          .timeout(const Duration(seconds: 5));
      return;
    } on Object catch (_) {
      // Offline or the API failed: retired at FCM below.
    }
    await _retireToken();
  }

  /// Retries of [_retireToken] while it can't reach FCM. Static, so they
  /// outlive the scope a sign-out ends; the next [start] cancels them.
  static Timer? _retireRetry;

  /// The API wasn't told (signed out offline, the session had ended, or the
  /// DELETE failed): deletes the token at FCM, so the API's next send to it
  /// fails and drops it, and the last account's pushes, message text
  /// included, stop reaching this phone. Offline it tries again every
  /// minute for a while.
  Future<void> _retireToken([int attempt = 0]) async {
    _retireRetry?.cancel();
    try {
      // The registration-token calls stay together (getToken above).
      // ignore: deprecated_member_use
      await _messaging.deleteToken();
    } on Object catch (_) {
      if (attempt < 10) {
        _retireRetry = Timer(
          const Duration(minutes: 1),
          () => unawaited(_retireToken(attempt + 1)),
        );
      }
    }
  }
}
