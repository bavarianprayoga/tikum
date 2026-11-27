import 'json.dart';

/// A person embedded in another object (host, participant, inviter).
/// Columns of `profiles` plus the computed `is_friend` and attendance counts.
class ProfileSummary {
  const ProfileSummary({
    required this.id,
    required this.name,
    required this.username,
    this.photoPath,
    this.isFriend = false,
    this.attendedCount,
    this.joinedCount,
    this.hostedCount,
  });

  factory ProfileSummary.fromJson(Json json) => ProfileSummary(
    id: json['id'] as String,
    name: json['name'] as String,
    username: json['username'] as String,
    photoPath: json['photo_path'] as String?,
    isFriend: json['is_friend'] as bool? ?? false,
    attendedCount: intOrNull(json['attended_count']),
    joinedCount: intOrNull(json['joined_count']),
    hostedCount: intOrNull(json['hosted_count']),
  );

  final String id;
  final String name;
  final String username;
  final String? photoPath;
  final bool isFriend;

  /// Sessions this person attended (counted from `participations.attended`).
  final int? attendedCount;

  /// Sessions this person joined.
  final int? joinedCount;

  /// Sessions this person hosted.
  final int? hostedCount;

  /// "Raka Pratama" -> "Raka".
  String get firstName => name.trim().split(RegExp(r'\s+')).first;

  /// "Andre Putra" -> "AP", "Hana" -> "H".
  String get initials {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    final letters = parts.take(2).map((p) => p[0].toUpperCase());
    return letters.join();
  }

  Json toJson() => {
    'id': id,
    'name': name,
    'username': username,
    'photo_path': photoPath,
    'is_friend': isFriend,
    'attended_count': attendedCount,
    'joined_count': joinedCount,
    'hosted_count': hostedCount,
  };

  @override
  bool operator ==(Object other) => other is ProfileSummary && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
