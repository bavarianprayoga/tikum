import 'json.dart';
import 'profile_summary.dart';

/// One person on the Participants / Attendance screens: the embedded
/// profile plus the `participations` columns of this session and a display
/// subtitle computed by the API ("Attended 12 of 13 · 2 mutual friends",
/// "New to Tikum · no sessions yet").
///
/// In [SessionParticipants.invited], [status] is the invitation status
/// (`pending`, `accepted`, `declined`, `expired`) and [source] is the
/// invitation source (`reschedule` or `friend`).
class ParticipantEntry {
  const ParticipantEntry({
    required this.user,
    required this.status,
    required this.subtitle,
    this.joinedAt,
    this.attended,
    this.isHost = false,
    this.source,
  });

  /// The JSON is flat: profile fields and participation fields side by side.
  factory ParticipantEntry.fromJson(Json json) => ParticipantEntry(
    user: ProfileSummary.fromJson(json),
    status: json['status'] as String,
    subtitle: json['subtitle'] as String? ?? '',
    joinedAt: parseTimeOrNull(json['joined_at']),
    attended: json['attended'] as bool?,
    isHost: json['is_host'] as bool? ?? false,
    source: json['source'] as String?,
  );

  final ProfileSummary user;

  /// `pending`, `joined`, `left`, `rejected` or `expired`.
  final String status;
  final String subtitle;
  final DateTime? joinedAt;

  /// Null until the host marks attendance.
  final bool? attended;
  final bool isHost;

  /// Invitation source, only set for invited entries.
  final String? source;

  String get id => user.id;

  Json toJson() => {
    ...user.toJson(),
    'status': status,
    'subtitle': subtitle,
    'joined_at': timeToJson(joinedAt),
    'attended': attended,
    'is_host': isHost,
    'source': source,
  };
}

/// GET /sessions/{id}/participants.
class SessionParticipants {
  const SessionParticipants({
    required this.sessionId,
    required this.requests,
    required this.joined,
    required this.reservedSlots,
    required this.maxParticipants,
    this.invited = const [],
  });

  factory SessionParticipants.fromJson(Json json) => SessionParticipants(
    sessionId: json['session_id'] as String,
    requests: asJsonList(json['requests'])
        .map(ParticipantEntry.fromJson)
        .toList(),
    joined: asJsonList(json['joined']).map(ParticipantEntry.fromJson).toList(),
    invited: asJsonList(json['invited'])
        .map(ParticipantEntry.fromJson)
        .toList(),
    reservedSlots: intOrNull(json['reserved_slots']) ?? 0,
    maxParticipants: intOrNull(json['max_participants']) ?? 0,
  );

  final String sessionId;

  /// Pending join requests (only sent to the host), oldest first.
  final List<ParticipantEntry> requests;

  /// Joined participants, host first.
  final List<ParticipantEntry> joined;

  /// Invitations sent for this session (only sent to the host).
  final List<ParticipantEntry> invited;
  final int reservedSlots;
  final int maxParticipants;

  /// Joined plus reserved: the "4" in "Joined · 4 of 6".
  int get takenCount => joined.length + reservedSlots;

  int get spotsLeft {
    final left = maxParticipants - takenCount;
    return left < 0 ? 0 : left;
  }

  bool get isFull => takenCount >= maxParticipants;

  Json toJson() => {
    'session_id': sessionId,
    'requests': requests.map((e) => e.toJson()).toList(),
    'joined': joined.map((e) => e.toJson()).toList(),
    'invited': invited.map((e) => e.toJson()).toList(),
    'reserved_slots': reservedSlots,
    'max_participants': maxParticipants,
  };
}
