import '../format.dart';
import 'json.dart';
import 'profile_summary.dart';

/// Row of `blocks` with the blocked person embedded (GET /blocks).
class BlockedUser {
  const BlockedUser({
    required this.id,
    required this.user,
    required this.createdAt,
  });

  factory BlockedUser.fromJson(Json json) => BlockedUser(
    id: json['id'] as String,
    user: ProfileSummary.fromJson(asJson(json['user'])),
    createdAt: parseTime(json['created_at']),
  );

  final String id;
  final ProfileSummary user;

  /// When the block was made.
  final DateTime createdAt;

  String get userId => user.id;

  /// "Blocked on 2 Nov".
  String get blockedOnText => blockedOnLabel(createdAt);

  Json toJson() => {
    'id': id,
    'blocked_id': user.id,
    'user': user.toJson(),
    'created_at': timeToJson(createdAt),
  };
}
