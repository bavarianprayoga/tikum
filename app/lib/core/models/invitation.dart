import 'json.dart';

/// Row of `invitations` for the current user.
class Invitation {
  const Invitation({
    required this.id,
    required this.sessionId,
    required this.source,
    required this.status,
    required this.sentAt,
  });

  factory Invitation.fromJson(Json json) => Invitation(
    id: json['id'] as String,
    sessionId: json['session_id'] as String,
    source: json['source'] as String,
    status: json['status'] as String,
    sentAt: parseTime(json['sent_at']),
  );

  final String id;
  final String sessionId;

  /// `reschedule` or `friend`.
  final String source;

  /// `pending`, `accepted`, `declined` or `expired`.
  final String status;
  final DateTime sentAt;

  bool get isPending => status == 'pending';
  bool get isAccepted => status == 'accepted';
  bool get isDeclined => status == 'declined';
  bool get isExpired => status == 'expired';
  bool get isFromFriend => source == 'friend';

  Json toJson() => {
    'id': id,
    'session_id': sessionId,
    'source': source,
    'status': status,
    'sent_at': timeToJson(sentAt),
  };
}
