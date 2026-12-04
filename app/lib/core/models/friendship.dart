import '../format.dart';
import 'json.dart';
import 'profile_summary.dart';
import 'session_summary.dart';

/// A `friendships` row as the caller sees it (objects.md § Friendship): the
/// friends list (`GET /friends`), friend requests (`status=incoming` /
/// `outgoing`), `POST` / `PATCH /friends` and `Profile.friendship`.
class Friendship {
  const Friendship({
    required this.id,
    required this.status,
    required this.direction,
    required this.user,
    required this.createdAt,
    this.nextSession,
  });

  factory Friendship.fromJson(Json json) => Friendship(
    id: json['id'] as String,
    status: json['status'] as String,
    direction: json['direction'] as String,
    user: ProfileSummary.fromJson(asJson(json['user'])),
    createdAt: parseTime(json['created_at']),
    nextSession: json['next_session'] == null
        ? null
        : SessionSummary.fromJson(asJson(json['next_session'])),
  );

  /// The friendship id (PATCH / DELETE /friends/{id}).
  final String id;

  /// `pending` or `accepted`.
  final String status;

  /// `incoming` (the other person sent it) or `outgoing` (I sent it).
  final String direction;

  /// The other person.
  final ProfileSummary user;
  final DateTime createdAt;

  /// Only on `GET /friends?status=accepted`: the friend's soonest upcoming
  /// session I may see.
  final SessionSummary? nextSession;

  bool get isAccepted => status == 'accepted';
  bool get isPending => status == 'pending';
  bool get isIncoming => direction == 'incoming';
  bool get isOutgoing => direction == 'outgoing';

  /// "Futsal 5v5 · Sun" (within a week) or "Coffee Cupping · 22 Nov".
  String? get nextSessionLabel {
    final s = nextSession;
    return s == null ? null : nextSessionLabelOf(s);
  }

  Json toJson() => {
    'id': id,
    'status': status,
    'direction': direction,
    'user': user.toJson(),
    'created_at': timeToJson(createdAt),
    'next_session': nextSession?.toJson(),
  };
}

/// "Futsal 5v5 · Sun" when [s] starts within a week, else
/// "Coffee Cupping · 22 Nov".
String nextSessionLabelOf(SessionSummary s) {
  final when = daysFromToday(s.startTime) < 7
      ? dayLabel(s.startTime).split(' ').first
      : shortDateLabel(s.startTime);
  return '${s.name} · $when';
}
