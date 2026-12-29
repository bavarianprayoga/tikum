import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_state.dart';
import 'sample_backend.dart';

/// Shown when a request gets no answer from the API (no network, timeout).
const String connectionErrorMessage =
    "Couldn't reach Tikum. Check your connection and try again.";

/// Shown for an API error the app has no copy for.
const String genericErrorMessage = 'Something went wrong. Try again.';

/// One invalid field of a `400 VALIDATION_FAILED` answer (conventions.md §
/// Errors): `path` names the field, e.g. `['address']`.
class ApiIssue {
  const ApiIssue({required this.path, required this.code, this.message});

  final List<String> path;
  final String code;
  final String? message;

  @override
  String toString() => 'ApiIssue(${path.join('.')}: $code)';
}

/// Error returned by the Tikum API. [statusCode] 0 means the request got no
/// answer ([connectionErrorMessage]).
///
/// [message] is what the screens show: the sample backend's text, or for an
/// answer from the API the app's copy for its [code] (`apiErrorCopy` in
/// api_client.dart). The API's own English `message` is kept in [detail] for
/// logs and never shown (docs/backend/api/conventions.md § Errors).
class TikumApiException implements Exception {
  const TikumApiException(
    this.statusCode,
    this.message, {
    this.code,
    this.detail,
    this.issues = const [],
    this.importantFields = const [],
    this.suggestion,
    this.suspendedUntil,
  });

  final int statusCode;
  final String message;

  /// The API's own `message`, for logs; `null` from the sample backend.
  final String? detail;

  /// `VALIDATION_FAILED`, `NOT_FOUND`, `PROFILE_REQUIRED`, …; `null` from the
  /// sample backend.
  final String? code;

  /// The invalid fields of a `VALIDATION_FAILED` answer.
  final List<ApiIssue> issues;

  /// The edited fields of an `IMPORTANT_CHANGE` answer that need a new
  /// session (sessions.md § Published sessions).
  final List<String> importantFields;

  /// A free username `POST /me` offers with `USERNAME_TAKEN` (me.md §
  /// POST /me), or null.
  final String? suggestion;

  /// When the suspension of an `ACCOUNT_SUSPENDED` answer ends
  /// (conventions.md § Errors), or null.
  final DateTime? suspendedUntil;

  /// App-side code for a request to the API that got no answer.
  static const networkUnavailable = 'NETWORK_UNAVAILABLE';

  @override
  String toString() =>
      'TikumApiException($statusCode${code == null ? '' : ' $code'}): '
      '${detail ?? message}';
}

/// Sends one request to the API: `ApiClient`, or a fake in tests.
abstract interface class ApiTransport {
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  });
}

/// The routes answered by the API instead of the sample backend, as
/// `METHOD /path` with `:name` for a path parameter. Screens move here one
/// route at a time once their models match the API contract, so the others
/// keep working on sample data (api-handoff § Order of work).
const Set<String> liveRoutes = {
  'POST /accounts/lookup',
  'GET /me',
  'POST /me',
  'PATCH /me',
  'GET /categories',
  'GET /areas/districts',
  'GET /home',
  'GET /sessions',
  'GET /sessions/:id',
  'GET /me/sessions',
  'GET /sessions/:id/participants',
  'POST /sessions/:id/join',
  'POST /sessions/:id/leave',
  'PATCH /sessions/:id/participants/:userId',
  'DELETE /me',
  'GET /users',
  'GET /users/suggestions',
  'GET /users/:id',
  'GET /users/:id/friends',
  'GET /users/:id/sessions',
  'GET /friends',
  'POST /friends',
  'PATCH /friends/:id',
  'DELETE /friends/:id',
  'GET /blocks',
  'POST /blocks',
  'DELETE /blocks/:userId',
  'POST /reports',
  'GET /notifications',
  'PATCH /notifications/:id',
  'POST /notifications/read',
  'GET /me/notification-settings',
  'PUT /me/notification-settings',
  'GET /places/autocomplete',
  'GET /places/reverse-geocode',
  'GET /places/:placeId',
  'GET /areas/nearby',
  'POST /sessions',
  'PATCH /sessions/:id',
  'DELETE /sessions/:id',
  'POST /sessions/:id/cancel',
  'POST /sessions/:id/reschedule',
  'PUT /sessions/:id/attendance',
  'POST /sessions/:id/invitations',
  'PATCH /invitations/:id',
  'GET /chats',
  'POST /chats',
  'GET /chats/:id',
  'PATCH /chats/:id',
  'POST /chats/:id/members',
  'GET /chats/:id/messages',
  'POST /chats/:id/messages',
  'POST /chats/:id/read',
  'DELETE /chats/:id/messages/:messageId',
  'PUT /chats/:id/messages/:messageId/reaction',
  'DELETE /chats/:id/messages/:messageId/reaction',
  'POST /chats/:id/messages/:messageId/hide',
  'PATCH /chats/:id/messages/:messageId',
  'PUT /chats/:id/pinned-message',
  'DELETE /chats/:id/pinned-message',
  'GET /chats/:id/media',
  'POST /uploads',
  'PUT /me/device-token',
  'DELETE /me/device-token/:token',
};

/// Whether `method path` matches one of `routes`.
bool matchesRoute(Set<String> routes, String method, String path) {
  final segments = Uri.parse(path).pathSegments;
  for (final route in routes) {
    final space = route.indexOf(' ');
    if (route.substring(0, space) != method) continue;
    final pattern = Uri.parse(route.substring(space + 1)).pathSegments;
    if (pattern.length != segments.length) continue;
    var matches = true;
    for (var i = 0; i < pattern.length && matches; i++) {
      matches = pattern[i].startsWith(':') || pattern[i] == segments[i];
    }
    if (matches) return true;
  }
  return false;
}

/// The single entry point for all data. Requests for [routes] go to [live]
/// (the API) when it's set; everything else is answered by the in-memory
/// [SampleBackend].
class TikumApi {
  TikumApi({SampleBackend? backend, this.live, Set<String>? routes})
    : _backend = backend ?? SampleBackend(),
      routes = routes ?? liveRoutes;

  final SampleBackend _backend;

  /// The API, or `null` to answer everything from sample data.
  final ApiTransport? live;

  final Set<String> routes;

  Future<Object?> get(String path, {Map<String, String>? query}) =>
      _send('GET', path, query: query);

  Future<Object?> post(String path, {Object? body}) =>
      _send('POST', path, body: body);

  Future<Object?> patch(String path, {Object? body}) =>
      _send('PATCH', path, body: body);

  Future<Object?> put(String path, {Object? body}) =>
      _send('PUT', path, body: body);

  Future<Object?> delete(String path, {Map<String, String>? query}) =>
      _send('DELETE', path, query: query);

  /// Every failure leaves as a [TikumApiException], so screens catch one
  /// type: a socket error, timeout or bad body becomes status 0.
  Future<Object?> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    try {
      final api = live;
      if (api != null && matchesRoute(routes, method, path)) {
        return await api.request(method, path, query: query, body: body);
      }
      return await _backend.handle(method, path, query: query, body: body);
    } on TikumApiException {
      rethrow;
    } on Exception {
      throw const TikumApiException(
        0,
        connectionErrorMessage,
        code: TikumApiException.networkUnavailable,
      );
    }
  }
}

/// The API when the app runs against it (`Env.live`; main.dart overrides
/// this), `null` on sample data.
final apiTransportProvider = Provider<ApiTransport?>((ref) => null);

/// One client per account, which also rebuilds every provider that reads the
/// API when the account changes.
final apiProvider = Provider<TikumApi>((ref) {
  ref.watch(authProvider.select((auth) => auth.userId));
  return TikumApi(live: ref.watch(apiTransportProvider));
});

/// Retry policy for [ProviderScope.retry]. Riverpod's default retries every
/// failure 10 times (about 38 s of spinner for a 404); only failures that can
/// pass on their own (no answer, or a 5xx) are retried, 3 times.
Duration? tikumRetry(int retryCount, Object error) {
  if (retryCount >= 3) return null;
  if (error is! TikumApiException) return null;
  if (error.statusCode != 0 && error.statusCode < 500) return null;
  return Duration(milliseconds: 200 << retryCount);
}
