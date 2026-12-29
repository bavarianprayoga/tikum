import '../format.dart';
import 'category.dart';
import 'friendship.dart';
import 'json.dart';
import 'profile_summary.dart';
import 'session_summary.dart';

/// GET /users/{id}: a person's Profile (objects.md § Profile), a
/// ProfileSummary plus their record, interests, the sessions they host next, and
/// our friendship.
class UserProfile {
  const UserProfile({
    required this.user,
    required this.attendance,
    required this.hostedCount,
    this.interests = const [],
    this.hostingSoon = const [],
    this.friendship,
    this.mutualFriendsCount = 0,
    this.mutualFriends = const [],
    this.friendsCount = 0,
  });

  /// The JSON is flat: ProfileSummary fields (with the flat
  /// `attended_count`, `attendance_recorded_count`, `hosted_count`) plus the
  /// ones below.
  factory UserProfile.fromJson(Json json) => UserProfile(
    user: ProfileSummary.fromJson(json),
    attendance: AttendanceRecord.fromFlatJson(json),
    hostedCount: json['hosted_count'] as int,
    interests: asJsonList(json['interests']).map(Category.fromJson).toList(),
    hostingSoon: asJsonList(json['hosting_soon'])
        .map(SessionSummary.fromJson)
        .toList(),
    friendship: json['friendship'] == null
        ? null
        : Friendship.fromJson(asJson(json['friendship'])),
    mutualFriendsCount: intOrNull(json['mutual_friends_count']) ?? 0,
    mutualFriends: asJsonList(json['mutual_friends'])
        .map(ProfileSummary.fromJson)
        .toList(),
    friendsCount: intOrNull(json['friends_count']) ?? 0,
  );

  final ProfileSummary user;
  final AttendanceRecord attendance;

  /// Sessions they hosted that took place.
  final int hostedCount;
  final List<Category> interests;

  /// Up to 5 upcoming sessions they host, soonest first. Empty when either
  /// of us blocked the other.
  final List<SessionSummary> hostingSoon;

  /// Our `friendships` row (pending or accepted), or null.
  final Friendship? friendship;
  final int mutualFriendsCount;

  /// Up to 3 of the mutual friends, by name, whatever their
  /// `friends_visibility`. Empty when I blocked them.
  final List<ProfileSummary> mutualFriends;
  final int friendsCount;

  String get id => user.id;
  String get name => user.name;
  String get firstName => user.firstName;

  bool get isBlocked => user.isBlocked;

  /// "Friends with Dimas and Tika", "Friends with Dimas, Tika and 3
  /// others": two names at most. Null when [mutualFriends] is empty.
  String? get mutualFriendsLine {
    if (mutualFriends.isEmpty) return null;
    final names = [for (final f in mutualFriends.take(2)) f.firstName];
    final others = mutualFriendsCount - names.length;
    if (others <= 0) return 'Friends with ${names.join(' and ')}';
    return 'Friends with ${names.join(', ')} and '
        '$others ${others == 1 ? 'other' : 'others'}';
  }

  Json toJson() => {
    'id': user.id,
    'username': user.username,
    'name': user.name,
    'photo_path': user.photoPath,
    'photo_url': user.photoUrl,
    'relationship': user.relationship.code,
    'interests': interests.map((c) => c.toJson()).toList(),
    'hosted_count': hostedCount,
    'attended_count': attendance.attended,
    'attendance_recorded_count': attendance.recorded,
    'friends_count': friendsCount,
    'mutual_friends_count': mutualFriendsCount,
    'mutual_friends': mutualFriends.map((f) => f.toJson()).toList(),
    'friendship': friendship?.toJson(),
    'hosting_soon': hostingSoon.map((s) => s.toJson()).toList(),
  };
}

/// A person on Add friends: an item of GET /users?q= (ProfileSummary plus
/// `mutual_friends_count`) or of GET /users/suggestions (`{user,
/// shared_session_count, last_shared_session}`).
class UserListEntry {
  const UserListEntry({
    required this.user,
    this.friendshipId,
    this.mutualFriendsCount = 0,
    this.sharedSessionCount = 0,
    this.lastSharedSession,
  });

  /// An item of GET /users.
  factory UserListEntry.fromJson(Json json) => UserListEntry(
    user: ProfileSummary.fromJson(json),
    friendshipId: json['friendship_id'] as String?,
    mutualFriendsCount: intOrNull(json['mutual_friends_count']) ?? 0,
  );

  /// An item of GET /users/suggestions.
  factory UserListEntry.fromSuggestionJson(Json json) => UserListEntry(
    user: ProfileSummary.fromJson(asJson(json['user'])),
    sharedSessionCount: intOrNull(json['shared_session_count']) ?? 0,
    lastSharedSession: json['last_shared_session'] == null
        ? null
        : SessionSummary.fromJson(asJson(json['last_shared_session'])),
  );

  final ProfileSummary user;

  /// Our friendship or request, to accept, cancel or end it.
  final String? friendshipId;

  /// Search results only.
  final int mutualFriendsCount;

  /// Suggestions only: sessions we were both in.
  final int sharedSessionCount;

  /// Suggestions only: the most recent of them.
  final SessionSummary? lastSharedSession;

  String get id => user.id;
  bool get isFriend => user.isFriend;

  /// Suggestions: "2 sessions together" and under it the latest of them,
  /// "Coffee Cupping". Otherwise "@raka · 2 mutual friends", or "@raka".
  String get subtitle {
    final shared = lastSharedSession;
    if (shared != null) {
      final n = sharedSessionCount;
      return '$n ${n == 1 ? 'session' : 'sessions'} together\n'
          '${shared.name}';
    }
    final n = mutualFriendsCount;
    return n > 0
        ? '@${user.username} · ${mutualFriendsLabel(n)}'
        : '@${user.username}';
  }
}
