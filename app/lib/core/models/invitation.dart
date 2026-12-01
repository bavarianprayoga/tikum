import 'json.dart';
import 'profile_summary.dart';

/// Row of `invitations` for the current user, plus the computed
/// `valid_until` (= the session's confirmation deadline) and `invited_by`
/// (the host, for source `friend`).
class Invitation {
  const Invitation({
    required this.id,
    required this.sessionId,
    required this.source,
    required this.status,
    required this.sentAt,
    this.validUntil,
    this.invitedBy,
  });

  factory Invitation.fromJson(Json json) => Invitation(
    id: json['id'] as String,
    sessionId: json['session_id'] as String,
    source: json['source'] as String,
    status: json['status'] as String,
    sentAt: parseTime(json['sent_at']),
    validUntil: parseTimeOrNull(json['valid_until']),
    invitedBy: json['invited_by'] == null
        ? null
        : ProfileSummary.fromJson(asJson(json['invited_by'])),
  );

  final String id;
  final String sessionId;

  /// `reschedule` or `friend`.
  final String source;

  /// `pending`, `accepted`, `declined` or `expired`.
  final String status;
  final DateTime sentAt;
  final DateTime? validUntil;
  final ProfileSummary? invitedBy;

  bool get isPending => status == 'pending';
  bool get isAccepted => status == 'accepted';
  bool get isDeclined => status == 'declined';
  bool get isExpired => status == 'expired';
  bool get isFromReschedule => source == 'reschedule';
  bool get isFromFriend => source == 'friend';

  Json toJson() => {
    'id': id,
    'session_id': sessionId,
    'source': source,
    'status': status,
    'sent_at': timeToJson(sentAt),
    'valid_until': timeToJson(validUntil),
    'invited_by': invitedBy?.toJson(),
  };
}
