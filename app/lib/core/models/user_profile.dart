import '../format.dart';
import 'category.dart';
import 'json.dart';
import 'profile_summary.dart';
import 'session.dart';

/// `none`, `friends`, `requested_by_me` (I sent a request) or
/// `requested_me` (they sent me one).
abstract final class FriendshipStatus {
  static const String none = 'none';
  static const String friends = 'friends';
  static const String requestedByMe = 'requested_by_me';
  static const String requestedMe = 'requested_me';
}

/// GET /users/{id}: a person's profile with stats, interests, the sessions
/// they host next, and our friendship.
class UserProfile {
  const UserProfile({
    required this.user,
    this.interests = const [],
    this.hostingSoon = const [],
    this.friendshipStatus = FriendshipStatus.none,
    this.friendshipId,
    this.mutualCount = 0,
    this.friendsCount = 0,
    this.isMe = false,
    this.isBlocked = false,
  });

  /// The JSON is flat: profile fields plus the ones below.
  factory UserProfile.fromJson(Json json) => UserProfile(
    user: ProfileSummary.fromJson(json),
    interests: asJsonList(json['interests']).map(Category.fromJson).toList(),
    hostingSoon: asJsonList(
      json['hosting_soon'],
    ).map(Session.fromJson).toList(),
    friendshipStatus:
        json['friendship_status'] as String? ?? FriendshipStatus.none,
    friendshipId: json['friendship_id'] as String?,
    mutualCount: intOrNull(json['mutual_count']) ?? 0,
    friendsCount: intOrNull(json['friends_count']) ?? 0,
    isMe: json['is_me'] as bool? ?? false,
    isBlocked: json['is_blocked'] as bool? ?? false,
  );

  /// Name, username and the attendance counts ("18 of 18", "6" hosted).
  final ProfileSummary user;
  final List<Category> interests;

  /// Upcoming and ongoing sessions they host, by start time.
  final List<Session> hostingSoon;

  /// See [FriendshipStatus].
  final String friendshipStatus;

  /// The `friendships` row for PATCH / DELETE /friends/{id}.
  final String? friendshipId;
  final int mutualCount;
  final int friendsCount;
  final bool isMe;
  final bool isBlocked;

  String get id => user.id;
  String get name => user.name;
  String get firstName => user.firstName;

  bool get isFriend => friendshipStatus == FriendshipStatus.friends;
  bool get isRequestedByMe =>
      friendshipStatus == FriendshipStatus.requestedByMe;
  bool get hasRequestedMe => friendshipStatus == FriendshipStatus.requestedMe;

  /// "18 of 18".
  String get attendedLabel =>
      '${user.attendedCount ?? 0} of ${user.joinedCount ?? 0}';

  /// "@raka · 2 mutual friends", or "@dita.w" without mutual friends.
  String get handleLine {
    final mutual = mutualFriendsLabel(mutualCount);
    return mutual == null
        ? '@${user.username}'
        : '@${user.username} · $mutual';
  }

  Json toJson() => {
    ...user.toJson(),
    'interests': interests.map((c) => c.toJson()).toList(),
    'hosting_soon': hostingSoon.map((s) => s.toJson()).toList(),
    'friendship_status': friendshipStatus,
    'friendship_id': friendshipId,
    'mutual_count': mutualCount,
    'friends_count': friendsCount,
    'is_me': isMe,
    'is_blocked': isBlocked,
  };
}

/// A person in GET /users?q= and GET /users/suggestions: profile plus a
/// subtitle ("Joined your Coffee Cupping · 2 mutual", "@raka · 2 mutual")
/// and our friendship.
class UserListEntry {
  const UserListEntry({
    required this.user,
    this.subtitle,
    this.friendshipStatus = FriendshipStatus.none,
    this.friendshipId,
    this.mutualCount = 0,
  });

  factory UserListEntry.fromJson(Json json) => UserListEntry(
    user: ProfileSummary.fromJson(json),
    subtitle: json['subtitle'] as String?,
    friendshipStatus:
        json['friendship_status'] as String? ?? FriendshipStatus.none,
    friendshipId: json['friendship_id'] as String?,
    mutualCount: intOrNull(json['mutual_count']) ?? 0,
  );

  final ProfileSummary user;
  final String? subtitle;

  /// See [FriendshipStatus].
  final String friendshipStatus;
  final String? friendshipId;
  final int mutualCount;

  String get id => user.id;

  bool get isFriend => friendshipStatus == FriendshipStatus.friends;
  bool get isRequestedByMe =>
      friendshipStatus == FriendshipStatus.requestedByMe;
  bool get hasRequestedMe => friendshipStatus == FriendshipStatus.requestedMe;

  Json toJson() => {
    ...user.toJson(),
    'subtitle': subtitle,
    'friendship_status': friendshipStatus,
    'friendship_id': friendshipId,
    'mutual_count': mutualCount,
  };
}
