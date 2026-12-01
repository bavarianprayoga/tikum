import 'json.dart';
import 'session.dart';

/// GET /sessions.
class SessionSearchResult {
  const SessionSearchResult({required this.total, required this.sessions});

  factory SessionSearchResult.fromJson(Json json) => SessionSearchResult(
    total: (json['total'] as num).toInt(),
    sessions: asJsonList(json['sessions']).map(Session.fromJson).toList(),
  );

  final int total;
  final List<Session> sessions;

  Json toJson() => {
    'total': total,
    'sessions': sessions.map((s) => s.toJson()).toList(),
  };
}
