import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/auth_state.dart';
import 'sample_backend.dart';

/// Shown when a request gets no answer from the API (no network, timeout).
const String connectionErrorMessage =
    "Couldn't reach Tikum. Check your connection and try again.";

/// Error returned by the Tikum API (HTTP status + message). [statusCode] 0
/// means the request got no answer ([connectionErrorMessage]).
class TikumApiException implements Exception {
  const TikumApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => 'TikumApiException($statusCode): $message';
}

/// The single entry point for all data. Its shape matches the future HTTP
/// client; in milestones 2 and 3 it is answered by an in-memory
/// [SampleBackend].
class TikumApi {
  TikumApi({SampleBackend? backend}) : _backend = backend ?? SampleBackend();

  final SampleBackend _backend;

  Future<Object?> get(String path, {Map<String, String>? query}) =>
      _send('GET', path, query: query);

  Future<Object?> post(String path, {Object? body}) =>
      _send('POST', path, body: body);

  Future<Object?> patch(String path, {Object? body}) =>
      _send('PATCH', path, body: body);

  Future<Object?> put(String path, {Object? body}) =>
      _send('PUT', path, body: body);

  Future<Object?> delete(String path) => _send('DELETE', path);

  /// Every failure leaves as a [TikumApiException], so screens catch one
  /// type: a socket error, timeout or bad body becomes status 0.
  Future<Object?> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    try {
      return await _backend.handle(method, path, query: query, body: body);
    } on TikumApiException {
      rethrow;
    } on Exception {
      throw const TikumApiException(0, connectionErrorMessage);
    }
  }
}

/// One client per signed-in user. Watching the sign-in state also rebuilds
/// every provider that reads the API, so signing out never leaves the last
/// user's data cached.
final apiProvider = Provider<TikumApi>((ref) {
  ref.watch(authProvider.select((auth) => auth.signedIn));
  return TikumApi();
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
