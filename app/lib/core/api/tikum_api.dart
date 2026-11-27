import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'sample_backend.dart';

/// Error returned by the Tikum API (HTTP status + message).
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
      _backend.handle('GET', path, query: query);

  Future<Object?> post(String path, {Object? body}) =>
      _backend.handle('POST', path, body: body);

  Future<Object?> patch(String path, {Object? body}) =>
      _backend.handle('PATCH', path, body: body);

  Future<Object?> put(String path, {Object? body}) =>
      _backend.handle('PUT', path, body: body);

  Future<Object?> delete(String path) => _backend.handle('DELETE', path);
}

final apiProvider = Provider<TikumApi>((ref) => TikumApi());
