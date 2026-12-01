import '../format.dart';
import 'area.dart';
import 'category.dart';
import 'json.dart';

/// GET /me: the signed-in user's `profiles` row with embedded home area and
/// interests, plus the computed `unread_notifications`.
class Me {
  const Me({
    required this.id,
    required this.username,
    required this.name,
    this.email,
    this.photoPath,
    this.homeArea,
    this.language = 'en',
    this.textSize = 'default',
    this.theme = 'system',
    this.messagePermission = 'everyone',
    this.interests = const [],
    this.unreadNotifications = 0,
    this.attendedCount,
    this.joinedCount,
    this.hostedCount,
    this.friendsCount,
  });

  factory Me.fromJson(Json json) => Me(
    id: json['id'] as String,
    username: json['username'] as String,
    name: json['name'] as String,
    email: json['email'] as String?,
    photoPath: json['photo_path'] as String?,
    homeArea: json['home_area'] == null
        ? null
        : Area.fromJson(asJson(json['home_area'])),
    language: json['language'] as String? ?? 'en',
    textSize: json['text_size'] as String? ?? 'default',
    theme: json['theme'] as String? ?? 'system',
    messagePermission: json['message_permission'] as String? ?? 'everyone',
    interests: asJsonList(json['interests']).map(Category.fromJson).toList(),
    unreadNotifications: intOrNull(json['unread_notifications']) ?? 0,
    attendedCount: intOrNull(json['attended_count']),
    joinedCount: intOrNull(json['joined_count']),
    hostedCount: intOrNull(json['hosted_count']),
    friendsCount: intOrNull(json['friends_count']),
  );

  final String id;
  final String username;
  final String name;

  /// From Supabase Auth (`auth.users`), not from `profiles`.
  final String? email;
  final String? photoPath;
  final Area? homeArea;

  /// `en` or `id`.
  final String language;

  /// `small`, `default`, `large` or `extra_large`.
  final String textSize;

  /// `dark`, `light` or `system`.
  final String theme;

  /// `everyone`, `friends` or `nobody`.
  final String messagePermission;
  final List<Category> interests;
  final int unreadNotifications;
  final int? attendedCount;
  final int? joinedCount;
  final int? hostedCount;

  /// Number of friends (sample-only fixed `friends_count`, 38 in Figma).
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
    'home_area': homeArea?.toJson(),
    'language': language,
    'text_size': textSize,
    'theme': theme,
    'message_permission': messagePermission,
    'interests': interests.map((c) => c.toJson()).toList(),
    'unread_notifications': unreadNotifications,
    'attended_count': attendedCount,
    'joined_count': joinedCount,
    'hosted_count': hostedCount,
    'friends_count': friendsCount,
  };
}
