import '../format.dart';
import 'area.dart';
import 'category.dart';
import 'json.dart';

/// GET /me (objects.md § Me): the signed-in user's `profiles` row with the
/// embedded home district and interests, plus the computed counts.
class Me {
  const Me({
    required this.id,
    required this.username,
    required this.name,
    this.email,
    this.photoPath,
    this.photoUrl,
    this.homeDistrict,
    this.messagePermission = 'everyone',
    this.friendsVisibility = 'friends',
    this.lastSeenVisibility = 'everyone',
    this.interests = const [],
    this.unreadNotificationCount = 0,
    this.unreadChatCount = 0,
    this.messageRequestCount = 0,
    this.attendedCount,
    this.attendanceRecordedCount,
    this.hostedCount,
    this.friendsCount,
  });

  factory Me.fromJson(Json json) => Me(
    id: json['id'] as String,
    username: json['username'] as String,
    name: json['name'] as String,
    email: json['email'] as String?,
    photoPath: json['photo_path'] as String?,
    photoUrl: json['photo_url'] as String?,
    homeDistrict: json['home_district'] == null
        ? null
        : District.fromJson(asJson(json['home_district'])),
    messagePermission: json['message_permission'] as String? ?? 'everyone',
    friendsVisibility: json['friends_visibility'] as String? ?? 'friends',
    lastSeenVisibility: json['last_seen_visibility'] as String? ?? 'everyone',
    interests: asJsonList(json['interests']).map(Category.fromJson).toList(),
    unreadNotificationCount: intOrNull(json['unread_notification_count']) ?? 0,
    unreadChatCount: intOrNull(json['unread_chat_count']) ?? 0,
    messageRequestCount: intOrNull(json['message_request_count']) ?? 0,
    attendedCount: intOrNull(json['attended_count']),
    attendanceRecordedCount: intOrNull(json['attendance_recorded_count']),
    hostedCount: intOrNull(json['hosted_count']),
    friendsCount: intOrNull(json['friends_count']),
  );

  final String id;
  final String username;
  final String name;

  /// From Supabase Auth (`auth.users`), not from `profiles`.
  final String? email;

  /// Path in the `avatars` bucket (sent back in PATCH /me).
  final String? photoPath;

  /// The photo to show: a public URL, or an asset path on sample data.
  final String? photoUrl;
  final District? homeDistrict;

  /// `everyone`, `friends` or `nobody`.
  final String messagePermission;

  /// Who may open my friends list: `everyone`, `friends` or `nobody`.
  /// Everyone always sees the count.
  final String friendsVisibility;

  /// Who sees my online / last seen: `everyone`, `friends` or `nobody`.
  /// Hiding mine hides everyone else's from me too (me.md § Last seen).
  final String lastSeenVisibility;
  final List<Category> interests;

  /// Home tab dot and the bell badge (objects.md § Me).
  final int unreadNotificationCount;

  /// Chats in Social → Messages with an unread message, muted ones
  /// included and the ones I archived left out (objects.md § Me).
  final int unreadChatCount;

  /// Pending message requests to me.
  final int messageRequestCount;

  /// The Social tab dot: an unread chat or a message request waits.
  bool get hasUnreadSocial => unreadChatCount > 0 || messageRequestCount > 0;

  /// "attended 12 of 13": participations (not as host) with
  /// `attended = true` / with attendance recorded.
  final int? attendedCount;
  final int? attendanceRecordedCount;
  final int? hostedCount;
  final int? friendsCount;

  bool get hasInterests => interests.isNotEmpty;

  String get firstName => name.trim().split(RegExp(r'\s+')).first;

  String get initials => initialsOf(name);

  Json toJson() => {
    'id': id,
    'username': username,
    'name': name,
    'email': email,
    'photo_path': photoPath,
    'photo_url': photoUrl,
    'home_district': homeDistrict?.toJson(),
    'message_permission': messagePermission,
    'friends_visibility': friendsVisibility,
    'last_seen_visibility': lastSeenVisibility,
    'interests': interests.map((c) => c.toJson()).toList(),
    'unread_notification_count': unreadNotificationCount,
    'unread_chat_count': unreadChatCount,
    'message_request_count': messageRequestCount,
    'attended_count': attendedCount,
    'attendance_recorded_count': attendanceRecordedCount,
    'hosted_count': hostedCount,
    'friends_count': friendsCount,
  };
}
