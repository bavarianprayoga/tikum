import '../format.dart';
import 'json.dart';
import 'profile_summary.dart';

/// A block of mine (social.md § GET /blocks, POST /blocks): `{user,
/// created_at}`.
class BlockedUser {
  const BlockedUser({required this.user, required this.createdAt});

  factory BlockedUser.fromJson(Json json) => BlockedUser(
    user: ProfileSummary.fromJson(asJson(json['user'])),
    createdAt: parseTime(json['created_at']),
  );

  final ProfileSummary user;

  final DateTime createdAt;

  String get userId => user.id;

  /// "Blocked on 2 Nov".
  String get blockedOnText => blockedOnLabel(createdAt);
}
