import 'package:dio/dio.dart';

import 'tikum_api.dart';

/// The session the API client signs requests with (Supabase Auth in the app,
/// a fake in tests).
abstract interface class AuthTokens {
  /// The current access token, or `null` when signed out.
  String? get accessToken;

  /// Refreshes the session; `false` when that failed.
  Future<bool> refresh();

  /// Ends the session after the API rejected a refreshed token.
  Future<void> signOut();
}

/// The Tikum API over HTTP (docs/frontend/architecture.md § API client).
///
/// - Base URL `${apiUrl}/v1`, bearer token from [AuthTokens] on every request.
/// - `401`: refresh the session once and repeat the request; a second `401`
///   signs out.
/// - `403 PROFILE_REQUIRED`: [onProfileRequired], so the router can send the
///   user to onboarding.
/// - Every error becomes a [TikumApiException] with the API's `code` and, for
///   `VALIDATION_FAILED`, its `issues`.
class ApiClient implements ApiTransport {
  ApiClient({
    required String apiUrl,
    required this.tokens,
    this.onProfileRequired,
    Dio? dio,
  }) : _dio = dio ?? Dio() {
    _dio.options
      ..baseUrl = '$apiUrl/v1'
      ..connectTimeout = const Duration(seconds: 10)
      ..receiveTimeout = const Duration(seconds: 20)
      ..contentType = Headers.jsonContentType
      ..responseType = ResponseType.json;
  }

  final AuthTokens tokens;
  final void Function()? onProfileRequired;
  final Dio _dio;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    try {
      return await _send(method, path, query, body);
    } on DioException catch (error) {
      if (error.response?.statusCode != 401) throw _toApiException(error);
    }
    // 401: the token expired between refreshes. Once more with a new one.
    if (await tokens.refresh()) {
      try {
        return await _send(method, path, query, body);
      } on DioException catch (error) {
        if (error.response?.statusCode != 401) throw _toApiException(error);
        await tokens.signOut();
        throw _toApiException(error);
      }
    }
    await tokens.signOut();
    throw const TikumApiException(
      401,
      'The session could not be refreshed',
      code: 'UNAUTHENTICATED',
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
    if (response.statusCode == 403 && code == 'PROFILE_REQUIRED') {
      onProfileRequired?.call();
    }
    return TikumApiException(
      response.statusCode ?? 0,
      json['message'] as String? ?? 'HTTP ${response.statusCode}',
      code: code,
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
    );
  }
}
