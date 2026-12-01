import 'json.dart';
import 'profile_summary.dart';
import 'session.dart';

/// Row of `notifications` plus the computed fields of GET /notifications.
///
/// Named TikumNotification because Flutter's widgets library already
/// exports a `Notification` class.
class TikumNotification {
  const TikumNotification({
    required this.id,
    required this.type,
    required this.content,
    required this.sentAt,
    required this.tab,
    required this.title,
    this.isRead = false,
    this.sessionId,
    this.actor,
    this.session,
    this.detail,
    this.friendRequestId,
  });

  factory TikumNotification.fromJson(Json json) => TikumNotification(
    id: json['id'] as String,
    type: json['type'] as String,
    content: json['content'] as String? ?? '',
    isRead: json['is_read'] as bool? ?? false,
    sentAt: parseTime(json['sent_at']),
    sessionId: json['session_id'] as String?,
    tab: json['tab'] as String? ?? 'system',
    title: json['title'] as String? ?? '',
    actor: json['actor'] == null
        ? null
        : ProfileSummary.fromJson(asJson(json['actor'])),
    session: json['session'] == null
        ? null
        : Session.fromJson(asJson(json['session'])),
    detail: json['detail'] as String?,
    friendRequestId: json['friend_request_id'] as String?,
  );

  final String id;

  /// session_reminder, under_minimum, price_changed, request_approved,
  /// session_cancelled, session_updated, invitation, friend_request,
  /// friend_accepted, report_reviewed, password_changed,
  /// message_request_removed or terms_updated.
  final String type;

  /// The message, e.g. "Starts Sat 15 Nov, 19:00 at GOR Bintaro.".
  final String content;
  final bool isRead;
  final DateTime sentAt;
  final String? sessionId;

  /// `sessions`, `friends` or `system`.
  final String tab;

  /// Session name, person's name, or the system title ("Report reviewed").
  final String title;

  /// The person a Friends notification is about (sample-only `actor_id`).
  final ProfileSummary? actor;

  /// The related session (for the date stub and to open it).
  final Session? session;

  /// Second line of a friend request: "Met at Board Game Night · 1 mutual
  /// friend".
  final String? detail;

  /// Set while the friend request is still pending: show Decline / Accept
  /// (PATCH or DELETE /friends/{id}).
  final String? friendRequestId;

  bool get isSessionTab => tab == 'sessions';
  bool get isFriendsTab => tab == 'friends';
  bool get isSystemTab => tab == 'system';
  bool get hasFriendRequestActions => friendRequestId != null;

  Json toJson() => {
    'id': id,
    'type': type,
    'content': content,
    'is_read': isRead,
    'sent_at': timeToJson(sentAt),
    'session_id': sessionId,
    'tab': tab,
    'title': title,
    'actor': actor?.toJson(),
    'session': session?.toJson(),
    'detail': detail,
    'friend_request_id': friendRequestId,
  };
}

/// One ActionCard in "Needs your action": a session I host that is under its
/// minimum after the deadline (Cancel session / Reschedule), or my pending
/// invitation (Decline / Accept & join).
class NeedsActionItem {
  const NeedsActionItem({
    required this.kind,
    required this.notificationId,
    required this.message,
    required this.sentAt,
    required this.session,
    this.isRead = false,
    this.invitationId,
    this.note,
  });

  factory NeedsActionItem.fromJson(Json json) => NeedsActionItem(
    kind: json['kind'] as String,
    notificationId: json['notification_id'] as String,
    message: json['message'] as String? ?? '',
    sentAt: parseTime(json['sent_at']),
    isRead: json['is_read'] as bool? ?? false,
    invitationId: json['invitation_id'] as String?,
    note: json['note'] as String?,
    session: Session.fromJson(asJson(json['session'])),
  );

  /// `under_minimum` or `invitation`.
  final String kind;

  /// The notification behind the card (PATCH /notifications/{id}).
  final String notificationId;

  /// "Only 2 of the 4 needed have joined.", "Tika invited you and your
  /// friend Dimas is going.".
  final String message;
  final DateTime sentAt;
  final bool isRead;

  /// For invitations: PATCH /invitations/{id}.
  final String? invitationId;

  /// "Invitation valid until Sun 16 Nov, 16:00 or until full".
  final String? note;
  final Session session;

  bool get isUnderMinimum => kind == 'under_minimum';
  bool get isInvitation => kind == 'invitation';

  Json toJson() => {
    'kind': kind,
    'notification_id': notificationId,
    'message': message,
    'sent_at': timeToJson(sentAt),
    'is_read': isRead,
    'invitation_id': invitationId,
    'note': note,
    'session': session.toJson(),
  };
}

/// GET /notifications?tab=: one tab of the Notifications screen.
class NotificationsTab {
  const NotificationsTab({
    required this.tab,
    this.needsAction = const [],
    this.newItems = const [],
    this.earlier = const [],
    this.unreadByTab = const {},
    this.unreadTotal = 0,
  });

  factory NotificationsTab.fromJson(Json json) => NotificationsTab(
    tab: json['tab'] as String,
    needsAction: asJsonList(json['needs_action'])
        .map(NeedsActionItem.fromJson)
        .toList(),
    newItems: asJsonList(json['new']).map(TikumNotification.fromJson).toList(),
    earlier: asJsonList(json['earlier'])
        .map(TikumNotification.fromJson)
        .toList(),
    unreadByTab: {
      for (final e
          in (json['unread_by_tab'] as Map<String, Object?>? ?? const {})
              .entries)
        e.key: (e.value as num).toInt(),
    },
    unreadTotal: intOrNull(json['unread_total']) ?? 0,
  );

  /// `sessions`, `friends` or `system`.
  final String tab;

  /// Sessions tab only.
  final List<NeedsActionItem> needsAction;

  /// Friends and System: the "New" group (the last two days).
  final List<TikumNotification> newItems;

  /// The "Earlier" group (on the Sessions tab: every notification that is
  /// not an action).
  final List<TikumNotification> earlier;

  /// Unread count per tab, for the SegmentedControl badges.
  final Map<String, int> unreadByTab;
  final int unreadTotal;

  int unreadIn(String tab) => unreadByTab[tab] ?? 0;

  bool get isEmpty =>
      needsAction.isEmpty && newItems.isEmpty && earlier.isEmpty;

  Json toJson() => {
    'tab': tab,
    'needs_action': needsAction.map((a) => a.toJson()).toList(),
    'new': newItems.map((n) => n.toJson()).toList(),
    'earlier': earlier.map((n) => n.toJson()).toList(),
    'unread_by_tab': unreadByTab,
    'unread_total': unreadTotal,
  };
}
