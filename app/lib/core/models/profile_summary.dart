import '../format.dart';
import 'json.dart';

/// "Raka Pratama" -> "Raka". A deleted account's name, "Deleted user"
/// (me.md § DELETE /me), stays whole.
String firstNameOf(String name) =>
    name == 'Deleted user' ? name : name.trim().split(RegExp(r'\s+')).first;

/// A person embedded in another object (host, participant, inviter).
/// Columns of `profiles` plus the computed `is_friend` and attendance counts.
class ProfileSummary {
  const ProfileSummary({
    required this.id,
    required this.name,
    required this.username,
    this.photoPath,
    this.photoUrl,
    this.isFriend = false,
    this.attendedCount,
    this.recordedCount,
    this.hostedCount,
  });

  /// The attendance record comes nested on the Session `host` and on
  /// Participant (`attendance {attended_count, recorded_count}`) and flat on
  /// Profile (`attended_count`, `attendance_recorded_count`), objects.md.
  factory ProfileSummary.fromJson(Json json) {
    final record = json['attendance'] as Json? ?? json;
    return ProfileSummary(
      id: json['id'] as String,
      name: json['name'] as String,
      username: json['username'] as String,
      photoPath: json['photo_path'] as String?,
      photoUrl: json['photo_url'] as String?,
      isFriend: json['is_friend'] as bool? ?? false,
      attendedCount: intOrNull(record['attended_count']),
      recordedCount: intOrNull(
        record['recorded_count'] ?? record['attendance_recorded_count'],
      ),
      hostedCount: intOrNull(json['hosted_count']),
    );
  }

  final String id;
  final String name;
  final String username;

  /// Path in the `avatars` bucket (not displayable; see [photoUrl]).
  final String? photoPath;

  /// The photo to show: a public URL from the API, or an asset path on
  /// sample data. Null without a photo.
  final String? photoUrl;
  final bool isFriend;

  /// Sessions this person attended (counted from `participations.attended`).
  final int? attendedCount;

  /// Sessions where this person's attendance was recorded: the "of 18" in
  /// "Attended 18 of 18".
  final int? recordedCount;

  /// Sessions this person hosted.
  final int? hostedCount;

  /// "Raka Pratama" -> "Raka".
  String get firstName => firstNameOf(name);

  /// "Andre Putra" -> "AP", "Hana" -> "H".
  String get initials => initialsOf(name);

  Json toJson() => {
    'id': id,
    'name': name,
    'username': username,
    'photo_path': photoPath,
    'photo_url': photoUrl,
    'is_friend': isFriend,
    'attendance': {
      'attended_count': attendedCount,
      'recorded_count': recordedCount,
    },
    'hosted_count': hostedCount,
  };

  @override
  bool operator ==(Object other) => other is ProfileSummary && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
