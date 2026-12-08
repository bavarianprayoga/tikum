import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/models/json.dart';
import 'package:tikum/core/providers.dart';

import 'test_app.dart';

/// GET /sessions over 60 matches, in pages of `limit` from `offset`
/// (conventions.md § Offset pagination), built from a sample session.
class _PagedSessions implements ApiTransport {
  _PagedSessions(this._session);

  final Json _session;
  final queries = <Map<String, String>>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    queries.add(query ?? const {});
    final offset = int.parse(query?['offset'] ?? '0');
    final limit = int.parse(query?['limit'] ?? '20');
    final ids = [for (var i = 0; i < 60; i++) 'p$i'];
    return {
      'items': [
        for (final id in ids.skip(offset).take(limit)) {..._session, 'id': id},
      ],
      'total': ids.length,
    };
  }
}

void main() {
  test('session search follows offset until it has every match', () async {
    final sample = asJson(
      asJsonList(asJson(await fileBackedApi().get('/sessions'))['items']).first,
    );
    final transport = _PagedSessions(sample);
    final container = ProviderContainer(
      overrides: [apiProvider.overrideWithValue(TikumApi(live: transport))],
    );
    addTearDown(container.dispose);

    final result = await container.read(
      sessionSearchProvider(const SessionQuery()).future,
    );

    expect(result.total, 60);
    expect(result.sessions, hasLength(60));
    expect(result.sessions.map((s) => s.id).toSet(), hasLength(60));
    expect(transport.queries.map((q) => q['offset']), [null, '50']);
  });
}
