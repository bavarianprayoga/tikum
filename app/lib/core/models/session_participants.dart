import 'invitation.dart';
import 'json.dart';
import 'profile_summary.dart';

/// One person on the Participants / Attendance screens (objects.md §
/// Participant): the user with their attendance record, plus the
/// `participations` columns of this session.
///
/// In [SessionParticipants.invited], [status] is the invitation status
/// (`pending`, `accepted`, `declined`, `expired`) and [source] is the
/// invitation source (`reschedule` or `friend`).
class ParticipantEntry {
  const ParticipantEntry({
    required this.user,
    required this.status,
    this.joinedAt,
    this.attended,
    this.isHost = false,
    this.mutualFriendsCount = 0,
    this.source,
  });

  /// `{user, status, joined_at, attended, is_host, attendance,
  /// mutual_friends_count}`. The `attendance` record is kept on [user].
  factory ParticipantEntry.fromJson(Json json) => ParticipantEntry(
    user: ProfileSummary.fromJson({
      ...asJson(json['user']),
      'attendance': json['attendance'],
    }),
    status: json['status'] as String,
    joinedAt: parseTimeOrNull(json['joined_at']),
    attended: json['attended'] as bool?,
    isHost: json['is_host'] as bool? ?? false,
    mutualFriendsCount: intOrNull(json['mutual_friends_count']) ?? 0,
  );

  /// An item of `invited`: `{invitation, user}`.
  factory ParticipantEntry.fromInvitedJson(Json json) {
    final invitation = Invitation.fromJson(asJson(json['invitation']));
    return ParticipantEntry(
      user: ProfileSummary.fromJson(asJson(json['user'])),
      status: invitation.status,
      source: invitation.source,
    );
  }

  final ProfileSummary user;

  /// `pending`, `joined`, `left`, `rejected` or `expired`.
  final String status;
  final DateTime? joinedAt;

  /// Null until the host marks attendance.
  final bool? attended;
  final bool isHost;

  /// Friends the caller and this person share; 0 on the caller's own entry.
  final int mutualFriendsCount;

  /// Invitation source, only set for invited entries.
  final String? source;

  String get id => user.id;

  /// "Attended 12 of 13 · 2 mutual friends", "Attended 24 of 24",
  /// "New to Tikum · no sessions yet"; empty without an attendance record
  /// (invited entries).
  String get subtitle {
    final attended = user.attendedCount;
    final recorded = user.recordedCount;
    if (attended == null || recorded == null) return '';
    if (recorded == 0) return 'New to Tikum · no sessions yet';
    final base = 'Attended $attended of $recorded';
    final mutual = mutualFriendsCount;
    if (mutual <= 0) return base;
    return '$base · $mutual mutual ${mutual == 1 ? 'friend' : 'friends'}';
  }

  Json toJson() => {
    'user': user.toJson()..remove('attendance'),
    'status': status,
    'joined_at': timeToJson(joinedAt),
    'attended': attended,
    'is_host': isHost,
    'attendance': {
      'attended_count': user.attendedCount,
      'recorded_count': user.recordedCount,
    },
    'mutual_friends_count': mutualFriendsCount,
  };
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
    invited: asJsonList(json['invited'])
        .map(ParticipantEntry.fromInvitedJson)
        .toList(),
    reservedSlots: intOrNull(json['reserved_slots']) ?? 0,
    maxParticipants: intOrNull(json['max_participants']) ?? 0,
  );

  final String sessionId;

  /// Pending join requests (only sent to the host), oldest first.
  final List<ParticipantEntry> requests;

  /// Joined participants, host first.
  final List<ParticipantEntry> joined;

  /// Pending invitations sent for this session (only sent to the host).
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
    'requests': requests.map((e) => e.toJson()).toList(),
    'joined': joined.map((e) => e.toJson()).toList(),
    'reserved_slots': reservedSlots,
    'max_participants': maxParticipants,
    'joined_count': joined.length,
  };
}
