import 'json.dart';
import 'profile_summary.dart';
import 'session_summary.dart';

/// Titles of System notifications (objects.md § Notification has no title:
/// the other tabs use the session name or the person's name).
const Map<String, String> systemNotificationTitles = {
  'report_reviewed': 'Report reviewed',
  'password_changed': 'Password changed',
  'message_request_removed': 'Message request removed',
  'terms_updated': 'Terms & privacy policy updated',
  'account_warning': 'Account warning',
};

/// The Notifications screen tabs (GET /notifications `tab`).
const List<String> notificationTabs = ['sessions', 'friends', 'system'];

/// `refs` of a Notification: the ids needed to act on it, only those that
/// apply (objects.md § Notification).
class NotificationRefs {
  const NotificationRefs({
    this.requesterId,
    this.invitationId,
    this.friendshipId,
  });

  factory NotificationRefs.fromJson(Json json) => NotificationRefs(
    requesterId: json['requester_id'] as String?,
    invitationId: json['invitation_id'] as String?,
    friendshipId: json['friendship_id'] as String?,
  );

  /// `join_request`: the person asking to join.
  final String? requesterId;

  /// `invitation`: my pending invitation to the session, else the latest
  /// (PATCH /invitations/{id}).
  final String? invitationId;

  /// `friend_request`, `friend_accepted`: our friendship while it exists.
  final String? friendshipId;

  Json toJson() => {
    'requester_id': ?requesterId,
    'invitation_id': ?invitationId,
    'friendship_id': ?friendshipId,
  };
}

/// Notification (objects.md § Notification), an item of GET /notifications.
///
/// Named TikumNotification because Flutter's widgets library already
/// exports a `Notification` class.
class TikumNotification {
  const TikumNotification({
    required this.id,
    required this.type,
    required this.tab,
    required this.content,
    required this.sentAt,
    this.isRead = false,
    this.session,
    this.actor,
    this.needsAction = false,
    this.refs = const NotificationRefs(),
  });

  factory TikumNotification.fromJson(Json json) => TikumNotification(
    id: json['id'] as String,
    type: json['type'] as String,
    tab: json['tab'] as String,
    content: json['content'] as String,
    isRead: json['is_read'] as bool,
    sentAt: parseTime(json['sent_at']),
    session: json['session'] == null
        ? null
        : SessionSummary.fromJson(asJson(json['session'])),
    actor: json['actor'] == null
        ? null
        : ProfileSummary.fromJson(asJson(json['actor'])),
    needsAction: json['needs_action'] as bool? ?? false,
    refs: json['refs'] == null
        ? const NotificationRefs()
        : NotificationRefs.fromJson(asJson(json['refs'])),
  );

  final String id;

  /// `join_request`, `participant_joined`, `participant_left`,
  /// `request_approved`, `request_rejected`, `request_expired`,
  /// `session_updated`, `price_changed`, `session_cancelled`,
  /// `under_minimum`, `invitation`, `session_reminder`, `friend_request`,
  /// `friend_accepted`, `report_reviewed`, `password_changed`,
  /// `message_request_removed`, `terms_updated` or `account_warning`
  /// (notifications.md § Types).
  final String type;

  /// `sessions`, `friends` or `system`.
  final String tab;

  /// The sentence to show, e.g. "Tika invited you to Morning Run 5K.".
  final String content;
  final bool isRead;
  final DateTime sentAt;

  /// The related session (for the date stub and to open it).
  final SessionSummary? session;

  /// The person who caused it.
  final ProfileSummary? actor;

  /// Still asks for an answer ("Waiting for you"), computed on every read.
  final bool needsAction;
  final NotificationRefs refs;

  String? get sessionId => session?.id;

  bool get isSessionTab => tab == 'sessions';
  bool get isFriendsTab => tab == 'friends';
  bool get isSystemTab => tab == 'system';

  bool get isUnderMinimum => type == 'under_minimum';
  bool get isInvitation => type == 'invitation';

  /// Session name, the person's name (Friends), or the System title
  /// ("Report reviewed").
  String get title {
    final s = session;
    if (s != null) return s.name;
    final a = actor;
    if (isFriendsTab && a != null) return a.name;
    return systemNotificationTitles[type] ?? 'Tikum';
  }

  /// A friend request still pending: show Decline / Accept (PATCH or
  /// DELETE /friends/{refs.friendshipId}).
  bool get hasFriendRequestActions =>
      type == 'friend_request' && needsAction && refs.friendshipId != null;

  TikumNotification copyWith({bool? isRead}) => TikumNotification(
    id: id,
    type: type,
    tab: tab,
    content: content,
    sentAt: sentAt,
    isRead: isRead ?? this.isRead,
    session: session,
    actor: actor,
    needsAction: needsAction,
    refs: refs,
  );

  Json toJson() => {
    'id': id,
    'type': type,
    'tab': tab,
    'content': content,
    'is_read': isRead,
    'sent_at': timeToJson(sentAt),
    'session': session?.toJson(),
    'actor': actor?.toJson(),
    'needs_action': needsAction,
    'refs': refs.toJson(),
  };
}

/// One page of GET /notifications: `{items, next_cursor, unread_counts}`.
class NotificationsPage {
  const NotificationsPage({
    required this.items,
    this.nextCursor,
    this.unreadCounts = const {},
  });

  factory NotificationsPage.fromJson(Json json) => NotificationsPage(
    items: asJsonList(json['items']).map(TikumNotification.fromJson).toList(),
    nextCursor: json['next_cursor'] as String?,
    unreadCounts: {
      for (final e
          in (json['unread_counts'] as Map<String, Object?>? ?? const {})
              .entries)
        e.key: (e.value as num).toInt(),
    },
  );

  final List<TikumNotification> items;
  final String? nextCursor;

  /// Unread notifications per tab, the same on every page.
  final Map<String, int> unreadCounts;
}

/// One tab of the Notifications screen: the "Waiting for you" group
/// (`needs_action=true`, every page) and the rest (`needs_action=false`),
/// loaded page by page (notifications.md § GET /notifications).
class NotificationsTab {
  const NotificationsTab({
    required this.tab,
    this.needsAction = const [],
    this.items = const [],
    this.nextCursor,
    this.unreadCounts = const {},
  });

  /// `sessions`, `friends` or `system`.
  final String tab;

  /// Notifications that still ask for an answer, newest first.
  final List<TikumNotification> needsAction;

  /// The other notifications loaded so far, newest first.
  final List<TikumNotification> items;

  /// The cursor of the next page of [items], null when all are loaded.
  final String? nextCursor;

  /// Unread count per tab, for the SegmentedControl badges.
  final Map<String, int> unreadCounts;

  int unreadIn(String tab) => unreadCounts[tab] ?? 0;

  int get unreadTotal => unreadCounts.values.fold(0, (sum, n) => sum + n);

  bool get hasMore => nextCursor != null;

  bool get isEmpty => needsAction.isEmpty && items.isEmpty;

  /// [needsAction] as "Waiting for you" shows them: the session that starts
  /// first on top, and of one session the newest first. One without its
  /// session (hidden by a block) comes last.
  List<TikumNotification> get waiting => [...needsAction]
    ..sort((a, b) {
      final (startA, startB) = (a.session?.startTime, b.session?.startTime);
      if (startA == null || startB == null) {
        return (startA == null ? 1 : 0) - (startB == null ? 1 : 0);
      }
      final byStart = startA.compareTo(startB);
      return byStart != 0 ? byStart : b.sentAt.compareTo(a.sentAt);
    });

  /// [needsAction] and [items] together, newest first.
  List<TikumNotification> get all =>
      [...needsAction, ...items]..sort((a, b) => b.sentAt.compareTo(a.sentAt));

  /// This tab with the next page of [items] appended.
  NotificationsTab withPage(NotificationsPage page) => NotificationsTab(
    tab: tab,
    needsAction: needsAction,
    items: [...items, ...page.items],
    nextCursor: page.nextCursor,
    unreadCounts: page.unreadCounts,
  );
}
