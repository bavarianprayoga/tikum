import 'json.dart';
import 'profile_summary.dart';

/// A pending `friendships` row sent to me (GET /friends?requests=true).
class FriendRequest {
  const FriendRequest({
    required this.id,
    required this.user,
    required this.createdAt,
    this.context,
    this.mutualCount = 0,
    this.subtitle,
  });

  factory FriendRequest.fromJson(Json json) => FriendRequest(
    id: json['id'] as String,
    user: ProfileSummary.fromJson(asJson(json['user'])),
    createdAt: parseTime(json['created_at']),
    context: json['context'] as String?,
    mutualCount: intOrNull(json['mutual_count']) ?? 0,
    subtitle: json['subtitle'] as String?,
  );

  /// The friendship id (PATCH / DELETE /friends/{id}).
  final String id;

  /// The person who sent the request.
  final ProfileSummary user;
  final DateTime createdAt;

  /// "Met at Board Game Night" (sample-only `request_context`).
  final String? context;
  final int mutualCount;

  /// UserRow subtitle: "Met at Board Game Night · 1 mutual".
  final String? subtitle;

  Json toJson() => {
    'id': id,
    'user': user.toJson(),
    'created_at': timeToJson(createdAt),
    'context': context,
    'mutual_count': mutualCount,
    'subtitle': subtitle,
  };
}
