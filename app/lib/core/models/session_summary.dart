import 'area.dart';
import 'category.dart';
import 'json.dart';

/// How long after the end the host can still mark attendance.
const attendanceWindow = Duration(hours: 48);

/// Whether the host can mark attendance at [now] (participation.md §
/// PUT /sessions/{id}/attendance): a `confirmed` or `finished` session,
/// from its start until [attendanceWindow] after its end. Outside it the API answers
/// `409 ATTENDANCE_WINDOW_CLOSED`.
bool attendanceOpen({
  required String status,
  required DateTime start,
  required DateTime end,
  required DateTime now,
}) =>
    (status == 'confirmed' || status == 'finished') &&
    !now.isBefore(start) &&
    !now.isAfter(end.add(attendanceWindow));

/// A compact session embedded in notifications, profiles, friendships and
/// suggestions (objects.md § SessionSummary). Screens that need more (fee,
/// spots) read the full Session with `sessionProvider(id)`.
class SessionSummary {
  const SessionSummary({
    required this.id,
    required this.name,
    required this.status,
    required this.category,
    required this.startTime,
    required this.endTime,
    required this.placeName,
    required this.area,
    this.customCategory,
    this.coverPhotoUrl,
  });

  factory SessionSummary.fromJson(Json json) => SessionSummary(
    id: json['id'] as String,
    name: json['name'] as String? ?? '',
    status: json['status'] as String,
    category: json['category'] == null
        ? Category.none
        : Category.fromJson(asJson(json['category'])),
    customCategory: json['custom_category'] as String?,
    startTime: parseTime(json['start_time']),
    endTime: parseTime(json['end_time']),
    placeName: json['place_name'] as String? ?? '',
    area: json['area'] == null
        ? Area.none
        : Area.fromJson(asJson(json['area'])),
    coverPhotoUrl: json['cover_photo_url'] as String?,
  );

  final String id;
  final String name;

  /// `open`, `confirmed`, `cancelled`, `rescheduled` or `finished`.
  final String status;
  final Category category;

  /// Set when the category is "Others", e.g. "Volunteering".
  final String? customCategory;
  final DateTime startTime;
  final DateTime endTime;
  final String placeName;
  final Area area;

  /// Public URL of the cover (an asset path on sample data), or null.
  final String? coverPhotoUrl;

  /// [attendanceOpen] at [now].
  bool isAttendanceOpenAt(DateTime now) =>
      attendanceOpen(status: status, start: startTime, end: endTime, now: now);

  /// "Volunteering" for Others with a custom category, else "Sports".
  String get categoryLabel =>
      (customCategory != null && customCategory!.isNotEmpty)
      ? customCategory!
      : category.name;

  /// [coverPhotoUrl], or the category image when there is none.
  String get coverImage => coverPhotoUrl ?? category.imagePath;

  Json toJson() => {
    'id': id,
    'name': name,
    'status': status,
    'category': category.id == Category.none.id ? null : category.toJson(),
    'custom_category': customCategory,
    'start_time': timeToJson(startTime),
    'end_time': timeToJson(endTime),
    'place_name': placeName,
    'area': area.id == Area.none.id ? null : area.toJson(),
    'cover_photo_url': coverPhotoUrl,
  };
}
