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
    this.isBlocked = false,
    this.canSeeFriends = true,
    this.createdAt,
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
    isBlocked: json['is_blocked'] as bool? ?? false,
    canSeeFriends: json['can_see_friends'] as bool? ?? true,
    createdAt: parseTimeOrNull(json['created_at']),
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

  /// I blocked this person.
  final bool isBlocked;

  /// Their `friends_visibility` lets me open their friends list (always
  /// on my own profile). The count shows either way.
  final bool canSeeFriends;
  final DateTime? createdAt;

  String get id => user.id;
  String get name => user.name;
  String get firstName => user.firstName;

  /// The `friendships` row for PATCH / DELETE /friends/{id}.
  String? get friendshipId => friendship?.id;

  bool get isFriend => friendship?.isAccepted ?? false;
  bool get isRequestedByMe =>
      (friendship?.isPending ?? false) && friendship!.isOutgoing;
  bool get hasRequestedMe =>
      (friendship?.isPending ?? false) && friendship!.isIncoming;

  /// "@raka · 2 mutual friends", or "@dita.w" without mutual friends or
  /// when [mutualFriendsLine] names them.
  String get handleLine {
    final mutual = mutualFriends.isEmpty
        ? mutualFriendsLabel(mutualFriendsCount)
        : null;
    return mutual == null ? '@${user.username}' : '@${user.username} · $mutual';
  }

  /// "Friends with Dimas and Tika", "Friends with Dimas, Tika and 3
  /// others", or null when [mutualFriends] is empty.
  String? get mutualFriendsLine {
    if (mutualFriends.isEmpty) return null;
    final names = [for (final f in mutualFriends) f.firstName];
    if (names.length >= mutualFriendsCount) {
      final last = names.removeLast();
      return names.isEmpty
          ? 'Friends with $last'
          : 'Friends with ${names.join(', ')} and $last';
    }
    final others = mutualFriendsCount - 2;
    return 'Friends with ${names.take(2).join(', ')} and '
        '$others ${others == 1 ? 'other' : 'others'}';
  }

  Json toJson() => {
    'id': user.id,
    'username': user.username,
    'name': user.name,
    'photo_path': user.photoPath,
    'photo_url': user.photoUrl,
    'is_friend': user.isFriend,
    'interests': interests.map((c) => c.toJson()).toList(),
    'hosted_count': hostedCount,
    'attended_count': attendance.attended,
    'attendance_recorded_count': attendance.recorded,
    'friends_count': friendsCount,
    'mutual_friends_count': mutualFriendsCount,
    'mutual_friends': mutualFriends.map((f) => f.toJson()).toList(),
    'friendship': friendship?.toJson(),
    'is_blocked': isBlocked,
    'can_see_friends': canSeeFriends,
    'hosting_soon': hostingSoon.map((s) => s.toJson()).toList(),
    'created_at': timeToJson(createdAt),
  };
}

/// A person on Add friends: an item of GET /users?q= (ProfileSummary plus
/// `mutual_friends_count`) or of GET /users/suggestions (`{user,
/// shared_session_count, last_shared_session}`).
class UserListEntry {
  const UserListEntry({
    required this.user,
    this.mutualFriendsCount = 0,
    this.sharedSessionCount = 0,
    this.lastSharedSession,
  });

  /// An item of GET /users.
  factory UserListEntry.fromJson(Json json) => UserListEntry(
    user: ProfileSummary.fromJson(json),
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

  /// Search results only.
  final int mutualFriendsCount;

  /// Suggestions only: sessions we were both in.
  final int sharedSessionCount;

  /// Suggestions only: the most recent of them.
  final SessionSummary? lastSharedSession;

  String get id => user.id;
  bool get isFriend => user.isFriend;

  /// Suggestions: "Met at Coffee Cupping" ("· 2 sessions together" when
  /// there were more). Search: "@raka · 2 mutual friends", or "@raka".
  String get subtitle {
    final shared = lastSharedSession;
    if (shared != null) {
      final n = sharedSessionCount;
      return n > 1
          ? 'Met at ${shared.name} · $n sessions together'
          : 'Met at ${shared.name}';
    }
    final n = mutualFriendsCount;
    return n > 0
        ? '@${user.username} · ${mutualFriendsLabel(n)}'
        : '@${user.username}';
  }
}
