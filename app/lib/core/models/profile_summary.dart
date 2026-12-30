import '../format.dart';
import 'json.dart';

/// "Raka Pratama" -> "Raka". A deleted account's name, "Deleted user"
/// (me.md § DELETE /me), stays whole.
String firstNameOf(String name) =>
    name == 'Deleted user' ? name : name.trim().split(RegExp(r'\s+')).first;

/// How often someone came to the sessions they joined, over the ones where
/// their attendance was recorded: "12 of 13" (objects.md § Participant,
/// `attendance`).
class AttendanceRecord {
  const AttendanceRecord({required this.attended, required this.recorded});

  factory AttendanceRecord.fromJson(Json json) => AttendanceRecord(
    attended: json['attended_count'] as int,
    recorded: json['recorded_count'] as int,
  );

  /// Me and Profile send the counts flat, with a longer name.
  factory AttendanceRecord.fromFlatJson(Json json) => AttendanceRecord(
    attended: json['attended_count'] as int,
    recorded: json['attendance_recorded_count'] as int,
  );

  final int attended;
  final int recorded;

  /// "12 of 13".
  String get label => '$attended of $recorded';

  Json toJson() => {'attended_count': attended, 'recorded_count': recorded};
}

/// How I relate to a person (objects.md § ProfileSummary, `relationship`).
enum Relationship {
  none('none'),
  requestSent('request_sent'),
  requestReceived('request_received'),
  friends('friends'),
  blocked('blocked');

  const Relationship(this.code);

  /// [none] on a device copy from before the API sent it.
  factory Relationship.fromJson(Object? code) =>
      values.firstWhere((value) => value.code == code, orElse: () => none);

  final String code;
}

/// A person embedded in another object (host, participant, inviter).
/// Columns of `profiles` plus how I relate to them.
class ProfileSummary {
  const ProfileSummary({
    required this.id,
    required this.name,
    required this.username,
    this.photoPath,
    this.photoUrl,
    this.relationship = Relationship.none,
  });

  factory ProfileSummary.fromJson(Json json) => ProfileSummary(
    id: json['id'] as String,
    name: json['name'] as String,
    username: json['username'] as String,
    photoPath: json['photo_path'] as String?,
    photoUrl: json['photo_url'] as String?,
    relationship: Relationship.fromJson(json['relationship']),
  );

  final String id;
  final String name;
  final String username;

  /// Path in the `avatars` bucket (not displayable; see [photoUrl]).
  final String? photoPath;

  /// The photo to show: a public URL from the API, or an asset path on
  /// sample data. Null without a photo.
  final String? photoUrl;
  final Relationship relationship;

  bool get isFriend => relationship == Relationship.friends;

  /// I blocked them.
  bool get isBlocked => relationship == Relationship.blocked;

  /// "@bima". Null for a deleted account, whose username is made from its id
  /// (me.md § DELETE /me).
  String? get handle => username.startsWith('deleted-') ? null : '@$username';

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
    'relationship': relationship.code,
  };

  /// Whether [query] is in the name or the username; "@bima" finds bima.
  bool matches(String query) {
    final q = query.trim().toLowerCase().replaceFirst('@', '');
    return name.toLowerCase().contains(q) || username.toLowerCase().contains(q);
  }

  @override
  bool operator ==(Object other) => other is ProfileSummary && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// A session's host: the person with their attendance record and the number
/// of sessions they hosted (objects.md § Session, `host`).
class SessionHost extends ProfileSummary {
  const SessionHost({
    required super.id,
    required super.name,
    required super.username,
    required this.attendance,
    required this.hostedCount,
    super.photoPath,
    super.photoUrl,
    super.relationship,
  });

  factory SessionHost.fromJson(Json json) {
    final person = ProfileSummary.fromJson(json);
    return SessionHost(
      id: person.id,
      name: person.name,
      username: person.username,
      photoPath: person.photoPath,
      photoUrl: person.photoUrl,
      relationship: person.relationship,
      attendance: AttendanceRecord.fromJson(asJson(json['attendance'])),
      hostedCount: json['hosted_count'] as int,
    );
  }

  final AttendanceRecord attendance;
  final int hostedCount;

  @override
  Json toJson() => {
    ...super.toJson(),
    'attendance': attendance.toJson(),
    'hosted_count': hostedCount,
  };
}
