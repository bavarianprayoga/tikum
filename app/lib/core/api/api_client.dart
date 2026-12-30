import 'dart:io' show HttpClient;

import 'package:dio/dio.dart';
import 'package:dio/io.dart' show IOHttpClientAdapter;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import '../models/json.dart' show parseTime;
import 'tikum_api.dart';

/// The session the API client signs requests with (Supabase Auth in the app,
/// a fake in tests).
abstract interface class AuthTokens {
  /// The signed-in user's id, or `null` when signed out.
  String? get userId;

  /// The current access token, or `null` when signed out.
  String? get accessToken;

  /// Refreshes the session; `false` when Auth refused it. Throws a
  /// [TikumApiException] with no answer (status 0) when Auth couldn't be
  /// reached, which keeps the session.
  Future<bool> refresh();

  /// Ends the session after the API rejected a refreshed token.
  Future<void> signOut();
}

/// What the app says for each API error `code` (conventions.md § Error
/// codes). The API's own `message` is English for logs and never shown.
/// Codes only a client bug causes (`BAD_REQUEST`, `MESSAGE_ID_CONFLICT`),
/// `INTERNAL_ERROR` and any code added later get [genericErrorMessage].
const Map<String, String> apiErrorCopy = {
  'VALIDATION_FAILED': 'Check what you entered and try again',
  'LOCATION_REQUIRED':
      'Turn on location or set your home area to filter by distance',
  'AREA_NOT_NEAR_PIN': "Pick an area near the session's location",
  'INVALID_FILE_PATH': "That file couldn't be used. Upload it again.",
  'UNAUTHENTICATED': 'Your login has expired. Log in again.',
  'ACCOUNT_SUSPENDED': 'Your account is suspended',
  'PROFILE_REQUIRED': 'Finish setting up your profile first',
  'PROFILE_NOT_FOUND': 'Finish setting up your profile first',
  'NOT_HOST': 'Only the host can do this',
  'NOT_FRIEND_OF_HOST': "Only the host's friends can join this session",
  'NOT_FRIENDS': 'You can only do this with your friends',
  'MESSAGE_NOT_ALLOWED': "You can't message this person",
  'MESSAGE_REQUEST_DECLINED': 'This person declined your message request',
  'NOT_FOUND': "This isn't available anymore",
  'PROFILE_EXISTS': 'Your profile is already set up',
  'USERNAME_TAKEN': 'This username is taken. Try another one.',
  'SESSION_NOT_JOINABLE': "This session has started or isn't going ahead",
  'SESSION_FULL': 'This session is full',
  'DEADLINE_PASSED': 'The confirmation deadline has passed',
  'REQUEST_REJECTED': 'The host declined your request to join',
  'REQUEST_NOT_PENDING': 'This request was already answered',
  'HOST_CANNOT_LEAVE':
      "You can't leave a session you host. "
      "Cancel it instead.",
  'SESSION_NOT_EDITABLE': "You can't edit this session anymore",
  'IMPORTANT_CHANGE': 'These changes need a new session',
  'SESSION_NOT_CANCELLABLE': "You can't cancel this session anymore",
  'SESSION_NOT_RESCHEDULABLE': "You can't reschedule this session",
  'NOT_A_DRAFT': 'You can only delete drafts. Cancel the session instead.',
  'INVITATION_EXPIRED': 'This invitation has expired',
  'INVALID_TRANSITION': 'This was already updated. Refresh and try again.',
  'ATTENDANCE_WINDOW_CLOSED':
      'You can mark attendance from the start until 48 hours after the end',
  'CHAT_ARCHIVED': "This chat is archived, so you can't send messages",
  'EDIT_WINDOW_CLOSED': 'You can only edit a message for 15 minutes',
  'ALREADY_FRIENDS': "You're already friends",
  'UPSTREAM_UNAVAILABLE':
      "A service we rely on isn't responding. Try again in a moment.",
  'TOO_MANY_REQUESTS': 'Too many tries. Wait a minute and try again.',
};

/// The Tikum API over HTTP (docs/frontend/architecture.md § API client).
///
/// - Base URL `${apiUrl}/v1`, bearer token from [AuthTokens] on every request.
/// - `401`: refresh the session once and repeat the request; a second `401`
///   signs out. Neither once the account that sent it is signed out: the
///   session is the next account's then.
/// - `403 PROFILE_REQUIRED` and `404 PROFILE_NOT_FOUND` (GET /me before
///   onboarding): [onProfileRequired], so the router can send the user to
///   onboarding.
/// - `403 ACCOUNT_SUSPENDED` (any request): [onSuspended] with
///   `suspended_until`, so the router shows only the suspension screen.
/// - Every error becomes a [TikumApiException] with the API's `code` and, for
///   `VALIDATION_FAILED`, its `issues`.
class ApiClient implements ApiTransport {
  ApiClient({
    required String apiUrl,
    required this.tokens,
    this.onProfileRequired,
    this.onSuspended,
    Dio? dio,
  }) : _http = dio == null && !kIsWeb ? HttpClient() : null,
       _dio = dio ?? Dio() {
    if (_http case final http?) {
      http.idleTimeout = _idleTime;
      _dio.httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () => http,
      );
    }
    _dio.options
      ..baseUrl = '$apiUrl/v1'
      ..connectTimeout = const Duration(seconds: 10)
      ..receiveTimeout = const Duration(seconds: 20)
      ..contentType = Headers.jsonContentType
      ..responseType = ResponseType.json;
  }

  /// Dio closes a connection after 3 idle seconds, so a tap after reading a
  /// screen would wait for a new one (TCP and TLS). Not longer than a minute: a
  /// connection the network dropped silently hangs a request until its timeout,
  /// and that gets likelier with the idle time.
  static const _idleTime = Duration(seconds: 60);

  /// Closes idle connections while the app is hidden, until the listener is
  /// disposed: the network can drop them while the phone sleeps. A request on
  /// its way still gets its answer, and its connection closes after it.
  AppLifecycleListener closeWhileHidden() => AppLifecycleListener(
    // Setting it restarts the timer of every idle connection.
    onHide: () => _http?.idleTimeout = Duration.zero,
    onShow: () => _http?.idleTimeout = _idleTime,
  );

  final AuthTokens tokens;
  final void Function()? onProfileRequired;
  final void Function(DateTime until)? onSuspended;

  /// Makes the connections; `null` on the web, where the browser does.
  final HttpClient? _http;
  final Dio _dio;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    final sender = tokens.userId;
    try {
      return await _send(method, path, query, body);
    } on DioException catch (error) {
      if (error.response?.statusCode != 401) throw _toApiException(error);
    }
    // 401: the token expired between refreshes. Once more with a new one.
    if (tokens.userId == sender &&
        await tokens.refresh() &&
        tokens.userId == sender) {
      try {
        return await _send(method, path, query, body);
      } on DioException catch (error) {
        if (error.response?.statusCode != 401) throw _toApiException(error);
        if (tokens.userId == sender) await tokens.signOut();
        throw _toApiException(error);
      }
    }
    if (tokens.userId == sender) await tokens.signOut();
    throw TikumApiException(
      401,
      apiErrorCopy['UNAUTHENTICATED']!,
      code: 'UNAUTHENTICATED',
      detail: 'The session could not be refreshed',
    );
  }

  Future<Object?> _send(
    String method,
    String path,
    Map<String, String>? query,
    Object? body,
  ) async {
    final token = tokens.accessToken;
    final response = await _dio.request<Object?>(
      path,
      queryParameters: query,
      data: body,
      options: Options(
        method: method,
        headers: {if (token != null) 'Authorization': 'Bearer $token'},
      ),
    );
    return response.data;
  }

  /// The API's error body (conventions.md § Errors), or a network error.
  TikumApiException _toApiException(DioException error) {
    final response = error.response;
    if (response == null) {
      return const TikumApiException(
        0,
        connectionErrorMessage,
        code: TikumApiException.networkUnavailable,
      );
    }
    final body = response.data;
    final json = body is Map<String, dynamic> ? body : const {};
    final code = json['code'] as String?;
    // No profile yet: onboarding creates it with POST /me (me.md).
    if ((response.statusCode == 403 && code == 'PROFILE_REQUIRED') ||
        (response.statusCode == 404 && code == 'PROFILE_NOT_FOUND')) {
      onProfileRequired?.call();
    }
    final suspendedUntil = code == 'ACCOUNT_SUSPENDED'
        ? parseTime(json['suspended_until'])
        : null;
    if (suspendedUntil != null) onSuspended?.call(suspendedUntil);
    return TikumApiException(
      response.statusCode ?? 0,
      apiErrorCopy[code] ?? genericErrorMessage,
      code: code,
      detail: json['message'] as String? ?? 'HTTP ${response.statusCode}',
      issues: [
        for (final issue in json['issues'] as List<Object?>? ?? const [])
          if (issue is Map<String, dynamic>)
            ApiIssue(
              path: [
                for (final part in issue['path'] as List<Object?>? ?? const [])
                  '$part',
              ],
              code: issue['code'] as String? ?? 'invalid',
              message: issue['message'] as String?,
            ),
      ],
      importantFields: [
        ...?(json['important_fields'] as List<Object?>?)?.cast<String>(),
      ],
      suggestion: json['suggestion'] as String?,
      suspendedUntil: suspendedUntil,
    );
  }
}
