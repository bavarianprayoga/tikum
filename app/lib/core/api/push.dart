import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/auth_state.dart' show authProvider;
import '../permission_turn.dart';
import '../providers.dart' show meProvider;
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
/// Friends tab of Notifications, anything else with a `session_id` -> that
/// session. Null when the data names nothing to open.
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
  return session == null ? null : '/session/$session';
}

/// Push notifications (architecture.md § Push notifications): permission,
/// the device token (me.md § PUT/DELETE /me/device-token), foreground
/// messages and taps.
abstract interface class PushService {
  /// Once the user has a profile: asks for permission, registers the token
  /// and listens. [open] goes to an in-app location (a tapped push);
  /// [show] gets a push that arrived in the foreground. Calling it again
  /// while started does nothing.
  Future<void> start({
    required void Function(String location) open,
    required void Function(PushMessage message) show,
  });

  /// Before sign-out: unregisters the token and stops listening. Never
  /// throws, so it can't block signing out.
  Future<void> stop();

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
  FcmPushService(this._ref);

  final Ref _ref;
  final _subscriptions = <StreamSubscription<Object?>>[];
  bool _started = false;

  // Once per app run, so the scope [TikumRoot] starts after a sign-out
  // (a new service) doesn't open the launching push again or ask again.
  static bool _initialHandled = false;

  /// Set once onboarding's Notifications step has asked (or was skipped).
  static bool _permissionAsked = false;
  String? _token;

  FirebaseMessaging get _messaging => FirebaseMessaging.instance;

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
    if (_started) return;
    _started = true;
    // Signed in again: this run registers whichever token FCM has now.
    _retireRetry?.cancel();
    try {
      // No profile yet (PROFILE_REQUIRED): onboarding first, then start
      // runs again (and on resume, main.dart).
      await _ref.read(meProvider.future);
    } on Object catch (_) {
      _started = false;
      return;
    }
    if (!_started) return;

    void openMessage(RemoteMessage message) {
      final route = pushRoute(message.data);
      if (route != null) open(route);
    }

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
      FirebaseMessaging.onMessageOpenedApp.listen(openMessage),
    ]);
    try {
      // Onboarding asks on its Notifications step; an account made before
      // that step is asked here, after any open location dialog.
      if (!_permissionAsked) {
        await inPermissionTurn(_messaging.requestPermission);
      }
      // ignore: deprecated_member_use
      final token = await _messaging.getToken();
      if (token != null) await _register(token);
    } on Object catch (_) {
      // No permission or no Play services: the app works without push.
    }
    if (!_initialHandled) {
      _initialHandled = true;
      try {
        final initial = await _messaging.getInitialMessage();
        if (initial != null && _started) openMessage(initial);
      } on Object catch (_) {
        // Opened without a tapped push.
      }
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

  /// PUT /me/device-token {token}.
  Future<void> _register(String token) async {
    _token = token;
    try {
      await _ref
          .read(apiProvider)
          .put('/me/device-token', body: {'token': token});
    } on Object catch (_) {
      // Retried on the next start.
    }
  }

  @override
  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    final subscriptions = [..._subscriptions];
    _subscriptions.clear();
    try {
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
      // Already signed out (the session ended): nothing to tell the API
      // with, so the token is retired at FCM.
      if (!_ref.read(authProvider).signedIn) {
        _token = null;
        await _retireToken();
        return;
      }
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
