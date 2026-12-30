import 'json.dart';
import 'session.dart';

/// GET /sessions: `{items, total}`, [total] counting every match.
class SessionSearchResult {
  const SessionSearchResult({required this.total, required this.sessions});

  factory SessionSearchResult.fromJson(Json json) => SessionSearchResult(
    total: (json['total'] as num).toInt(),
    sessions: asItems(json).map(Session.fromJson).toList(),
  );

  final int total;
  final List<Session> sessions;
}
