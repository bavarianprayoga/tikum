import 'invitation.dart';
import 'json.dart';
import 'profile_summary.dart';

/// One person on the Participants / Attendance screens (objects.md §
/// Participant): the user and their attendance record, plus the
/// `participations` columns of this session.
class ParticipantEntry {
  const ParticipantEntry({
    required this.user,
    required this.attendance,
    required this.status,
    this.joinedAt,
    this.attended,
    this.isHost = false,
    this.mutualFriendsCount = 0,
  });

  /// `{user, status, joined_at, attended, is_host, attendance,
  /// mutual_friends_count}`.
  factory ParticipantEntry.fromJson(Json json) => ParticipantEntry(
    user: ProfileSummary.fromJson(asJson(json['user'])),
    attendance: AttendanceRecord.fromJson(asJson(json['attendance'])),
    status: json['status'] as String,
    joinedAt: parseTimeOrNull(json['joined_at']),
    attended: json['attended'] as bool?,
    isHost: json['is_host'] as bool? ?? false,
    mutualFriendsCount: intOrNull(json['mutual_friends_count']) ?? 0,
  );

  final ProfileSummary user;

  /// Over every session they joined, this one included once it's marked.
  final AttendanceRecord attendance;

  /// `pending`, `joined`, `left`, `rejected` or `expired`.
  final String status;
  final DateTime? joinedAt;

  /// At this session; null until the host marks attendance.
  final bool? attended;
  final bool isHost;

  /// Friends the caller and this person share; 0 on the caller's own entry.
  final int mutualFriendsCount;

  String get id => user.id;

  /// "Attended 12 of 13 · 2 mutual friends", "Attended 24 of 24",
  /// "New to Tikum".
  String get subtitle {
    if (attendance.recorded == 0) return 'New to Tikum';
    final base = 'Attended ${attendance.label}';
    final mutual = mutualFriendsCount;
    if (mutual <= 0) return base;
    return '$base · $mutual mutual ${mutual == 1 ? 'friend' : 'friends'}';
  }

  Json toJson() => {
    'user': user.toJson(),
    'status': status,
    'joined_at': timeToJson(joinedAt),
    'attended': attended,
    'is_host': isHost,
    'attendance': attendance.toJson(),
    'mutual_friends_count': mutualFriendsCount,
  };
}

/// Someone the host or a reschedule invited (objects.md § Participant,
/// `invited`).
class InvitedPerson {
  const InvitedPerson({required this.user, required this.invitation});

  factory InvitedPerson.fromJson(Json json) => InvitedPerson(
    user: ProfileSummary.fromJson(asJson(json['user'])),
    invitation: Invitation.fromJson(asJson(json['invitation'])),
  );

  final ProfileSummary user;
  final Invitation invitation;
}

/// GET /sessions/{id}/participants. The answer carries no session id: it
/// is the id the request was made for.
class SessionParticipants {
  const SessionParticipants({
    required this.sessionId,
    required this.requests,
    required this.joined,
    required this.reservedSlots,
    required this.maxParticipants,
    this.invited = const [],
  });

  factory SessionParticipants.fromJson(
    Json json, {
    required String sessionId,
  }) => SessionParticipants(
    sessionId: sessionId,
    requests: asJsonList(json['requests'])
        .map(ParticipantEntry.fromJson)
        .toList(),
    joined: asJsonList(json['joined']).map(ParticipantEntry.fromJson).toList(),
    invited: asJsonList(json['invited']).map(InvitedPerson.fromJson).toList(),
    reservedSlots: intOrNull(json['reserved_slots']) ?? 0,
    maxParticipants: intOrNull(json['max_participants']) ?? 0,
  );

  final String sessionId;

  /// Pending join requests (only sent to the host), oldest first.
  final List<ParticipantEntry> requests;

  /// Joined participants, host first.
  final List<ParticipantEntry> joined;

  /// Pending invitations sent for this session (only sent to the host).
  final List<InvitedPerson> invited;
  final int reservedSlots;
  final int maxParticipants;

  /// Joined plus reserved: the "4" in "4 of 6 joined".
  int get takenCount => joined.length + reservedSlots;

  int get spotsLeft {
    final left = maxParticipants - takenCount;
    return left < 0 ? 0 : left;
  }

  bool get isFull => takenCount >= maxParticipants;

  Json toJson() => {
    'requests': requests.map((e) => e.toJson()).toList(),
    'joined': joined.map((e) => e.toJson()).toList(),
    'reserved_slots': reservedSlots,
    'max_participants': maxParticipants,
    'joined_count': joined.length,
  };
}
