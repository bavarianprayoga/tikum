import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/clock.dart' show tikumNow;
import '../../core/format.dart';
import '../../core/haptics.dart';
import '../../core/models/models.dart'
    show NotificationsTab, Session, TikumNotification;
import '../../core/motion.dart';
import '../../core/pending.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/pull_to_refresh.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/illustration.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/profile_widgets.dart';
import '../../core/widgets/skeleton.dart';
import '../../core/widgets/undo_toasts.dart';
import '../participants/participant_avatars.dart';
import '../sessions/host_session_view.dart'
    show showCancelSessionDialog, showRescheduleSheet;
import '../users/user_widgets.dart';

const List<String> _tabs = ['sessions', 'friends', 'system'];
const List<String> _tabLabels = ['Sessions', 'Friends', 'System'];

/// Where a tapped notification about a session opens at [now]; null
/// without a session. The only reminder sent at or after the end is the
/// host's attendance reminder (jobs.md § session-reminder): it opens Mark
/// attendance while that's open, and later (or once the session was
/// cancelled) the session, as the host page then offers nothing to mark
/// and the API refuses `409 ATTENDANCE_WINDOW_CLOSED`.
String? notificationSessionLocation(TikumNotification n, DateTime now) {
  final session = n.session;
  if (session == null) return null;
  final attendance =
      n.type == 'session_reminder' &&
      !n.sentAt.isBefore(session.endTime) &&
      session.isAttendanceOpenAt(now);
  return attendance
      ? '/session/${session.id}/attendance'
      : '/session/${session.id}';
}

/// Notifications (Figma 3a Sessions, 3b / 3d Friends and System): unread
/// badges per tab, "Waiting for you" with only its top card in full, so New
/// stays in view, and New / Earlier groups. Opening a tab marks its
/// notifications read; they stay under New, with their dots, until they are
/// answered or the screen is left.
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key, this.initialTab = 0});

  /// 0 Sessions, 1 Friends, 2 System.
  final int initialTab;

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen>
    with UndoToasts {
  late int _tab = widget.initialTab.clamp(0, _tabs.length - 1).toInt();

  /// Ids that were unread when they were first shown (dots stay on).
  final Set<String> _seenUnread = {};

  /// Tabs already marked read during this visit.
  final Set<String> _markedTabs = {};

  /// Per tab: its cards fade in on its first load ([FirstLoadFadeIn]).
  final Map<String, FirstLoadReveal> _reveals = {};

  /// Ids that waited for an answer during this visit.
  final Set<String> _waited = {};

  /// What waited and was answered isn't new anymore.
  bool _unread(TikumNotification n) =>
      (!n.isRead || _seenUnread.contains(n.id)) &&
      (n.needsAction || !_waited.contains(n.id));

  /// The API has no New / Earlier split: New is what was unread when the tab
  /// opened. What still waits for an answer (a friend request) counts as new.
  bool _isNew(TikumNotification n) => _unread(n) || n.needsAction;

  /// POST /notifications/read {tab} once per visit, when the tab has unread
  /// notifications.
  void _markTabRead(NotificationsTab data) {
    if (_markedTabs.contains(data.tab)) return;
    _markedTabs.add(data.tab);
    final ids = [
      for (final n in data.all)
        if (!n.isRead) n.id,
    ];
    if (ids.isEmpty) return;
    _seenUnread.addAll(ids);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(notificationActionsProvider)
          .markTabRead(data.tab)
          .catchError((Object _) {});
    });
  }

  void _markRead(String id, bool isRead) {
    if (isRead) return;
    ref
        .read(notificationActionsProvider)
        .markRead(id)
        .catchError((Object _) {});
  }

  void _openSession(String sessionId) => context.push('/session/$sessionId');

  // ------------------------------------------------------------ actions

  Future<void> _hostAction(
    TikumNotification n,
    Session s, {
    required bool cancel,
  }) async {
    _markRead(n.id, n.isRead);
    context.push('/session/${s.id}');
    // Let the host view's route land first, then open its dialog / sheet on
    // top of it.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    if (cancel) {
      await showCancelSessionDialog(context, s);
    } else {
      await showRescheduleSheet(context, s);
    }
  }

  Future<bool> _declineInvitation(TikumNotification n, Session s) async {
    final invitationId = n.refs.invitationId;
    if (invitationId == null) return false;
    final actions = ref.read(sessionActionsProvider);
    // The toast can outlive this screen.
    final navigator = Navigator.of(context);
    _markRead(n.id, n.isRead);
    return runWithToast(
      context,
      () => actions.respondToInvitation(invitationId, 'declined', s.id),
      key: ('invitation', invitationId),
      message: 'Invitation declined',
      actionLabel: 'Undo',
      onAction: () async {
        try {
          await actions.respondToInvitation(invitationId, 'pending', s.id);
        } on TikumApiException catch (e) {
          if (navigator.mounted) showTikumToast(navigator.context, e.message);
        }
      },
    );
  }

  /// PATCH /sessions/{id}/participants/{requester} {status: joined |
  /// rejected}. A rejection can't be undone (participation.md).
  Future<bool> _answerRequest(
    TikumNotification n,
    Session s,
    String requesterId, {
    required bool approve,
  }) async {
    _markRead(n.id, n.isRead);
    final who = n.actor?.firstName;
    final ok = await runWithToast(
      context,
      () => ref
          .read(hostActionsProvider)
          .respondToRequest(s.id, requesterId, approve),
      key: ('request', s.id, requesterId),
      message: approve
          ? '${who ?? 'They'} joined ${s.name}'
          : who == null
          ? 'Request declined'
          : "You declined $who's request",
    );
    if (ok && approve) TikumHaptics.success();
    return ok;
  }

  Future<bool> _acceptInvitation(TikumNotification n, Session s) async {
    final invitationId = n.refs.invitationId;
    if (invitationId == null) return false;
    _markRead(n.id, n.isRead);
    final ok = await runWithToast(
      context,
      () => ref
          .read(sessionActionsProvider)
          .respondToInvitation(invitationId, 'accepted', s.id),
      key: ('invitation', invitationId),
      message: 'You joined ${s.name}',
    );
    if (ok) TikumHaptics.success();
    return ok;
  }

  Future<bool> _declineFriend(TikumNotification n) async {
    final requestId = n.refs.friendshipId;
    if (requestId == null) return false;
    return declineFriendRequest(ref, this, requestId);
  }

  Future<bool> _acceptFriend(TikumNotification n) async {
    final requestId = n.refs.friendshipId;
    if (requestId == null) return false;
    final name = n.actor?.firstName ?? n.title;
    return runWithToast(
      context,
      () => ref.read(socialActionsProvider).acceptFriend(requestId),
      key: ('friendship', n.actor?.id ?? requestId),
      message: 'You and $name are now friends',
    );
  }

  void _openNotification(TikumNotification n) {
    _markRead(n.id, n.isRead);
    final location = notificationSessionLocation(n, tikumNow());
    if (location != null) {
      context.push(location);
      return;
    }
    final actor = n.actor;
    if (n.isFriendsTab && actor != null) {
      openUserProfile(context, actor.id);
      return;
    }
    switch (n.type) {
      case 'password_changed':
        context.push('/settings');
      case 'terms_updated':
        context.push('/settings/terms');
      default:
        break;
    }
  }

  // ------------------------------------------------------------ cards

  /// The top "Waiting for you" card: the notification's embedded session is a
  /// summary, so the card reads the full Session (fee, spots); a plain card
  /// shows until it loads.
  Widget _actionCard(TikumNotification n) {
    final sessionId = n.sessionId;
    if (sessionId == null) return _card(n);
    return Consumer(
      builder: (context, ref, _) {
        final s = ref.watch(sessionProvider(sessionId)).value;
        if (s == null) return _card(n);
        return _sessionActionCard(n, s);
      },
    );
  }

  Widget _sessionActionCard(TikumNotification n, Session s) {
    final km = s.distanceKm;
    final location = sessionPlaceLabel(s);
    final distance = km == null ? null : distanceLabel(km);
    final underMinimum = n.isUnderMinimum;
    // A host's join request: Approve or Reject the requester, as on Manage
    // participants (app-structure.md § Requests). Pending requests expire
    // at the deadline, so only Reject stays.
    final requesterId = n.type == 'join_request' ? n.refs.requesterId : null;
    if (requesterId != null) {
      final expired = s.isPastDeadline;
      return TikumActionCard(
        key: ValueKey('action-${n.id}'),
        categoryName: s.categoryLabel,
        categoryColor: TikumColors.category(s.category.slug),
        whenLabel: cardWhenLabel(s.startTime),
        title: s.name,
        time: notificationAgoLabel(n.sentAt),
        unread: _unread(n),
        message: n.content,
        locationLine: location,
        distance: distance,
        feeLabel: feeShort(s),
        filled: s.takenCount,
        max: s.maxParticipants,
        minLabel: 'min ${s.minParticipants}',
        note: expired
            ? 'Requests expired at the deadline'
            : 'Approve before ${dayTimeLabel(s.confirmationDeadline)}',
        secondaryLabel: 'Decline',
        secondaryAnswer: 'Declined',
        onSecondary: () => _answerRequest(n, s, requesterId, approve: false),
        primaryLabel: 'Approve',
        primaryAnswer: 'Approved',
        onPrimary: expired
            ? null
            : () => _answerRequest(n, s, requesterId, approve: true),
        onTap: () {
          _markRead(n.id, n.isRead);
          _openSession(s.id);
        },
      );
    }
    final until = s.myInvitation?.validUntil ?? s.confirmationDeadline;
    return TikumActionCard(
      key: ValueKey('action-${n.id}'),
      categoryName: s.categoryLabel,
      categoryColor: TikumColors.category(s.category.slug),
      whenLabel: cardWhenLabel(s.startTime),
      title: s.name,
      time: notificationAgoLabel(n.sentAt),
      unread: _unread(n),
      message: n.content,
      locationLine: location,
      distance: distance,
      feeLabel: feeShort(s),
      filled: s.takenCount,
      max: s.maxParticipants,
      minLabel: 'min ${s.minParticipants}',
      note: n.isInvitation
          ? 'Join by ${dayTimeLabel(until)}, unless it fills up first'
          : null,
      secondaryLabel: underMinimum ? 'Cancel session' : 'Decline',
      secondaryAnswer: 'Declined',
      onSecondary: underMinimum
          ? () => unawaited(_hostAction(n, s, cancel: true))
          : () => _declineInvitation(n, s),
      primaryLabel: underMinimum ? 'Reschedule' : 'Accept & join',
      primaryAnswer: 'You joined',
      onPrimary: underMinimum
          ? () => unawaited(_hostAction(n, s, cancel: false))
          : () => _acceptInvitation(n, s),
      onTap: () {
        _markRead(n.id, n.isRead);
        _openSession(s.id);
      },
    );
  }

  static TikumIcons _systemIcon(String type) => switch (type) {
    'report_reviewed' => TikumIcons.shieldCheck,
    'password_changed' => TikumIcons.key,
    'message_request_removed' => TikumIcons.shieldX,
    'terms_updated' => TikumIcons.fileText,
    'account_warning' => TikumIcons.alert,
    _ => TikumIcons.info,
  };

  Widget _card(TikumNotification n) {
    final time = notificationAgoLabel(n.sentAt);
    final unread = _unread(n);
    final faded = !_isNew(n);
    final key = ValueKey('notification-${n.id}');
    final session = n.session;
    if (n.isSessionTab && session != null) {
      final date = shortDateLabel(session.startTime).split(' ');
      return TikumNotificationCard.session(
        key: key,
        day: date.first,
        month: date.last,
        categoryColor: TikumColors.category(session.category.slug),
        title: n.title,
        time: time,
        message: n.content,
        unread: unread,
        faded: faded,
        onTap: () => _openNotification(n),
      );
    }
    final actor = n.actor;
    if (n.isFriendsTab && actor != null) {
      final pending = n.hasFriendRequestActions;
      return TikumNotificationCard.friend(
        key: key,
        initials: actor.initials,
        avatarColor: avatarColorFor(actor.id),
        photoUrl: actor.photoUrl,
        title: n.title,
        time: time,
        message: n.content,
        unread: unread,
        faded: faded,
        onDecline: pending ? () => _declineFriend(n) : null,
        onAccept: pending ? () => _acceptFriend(n) : null,
        onTap: () => _openNotification(n),
      );
    }
    return TikumNotificationCard.system(
      key: key,
      icon: _systemIcon(n.type),
      title: n.title,
      time: time,
      message: n.content,
      unread: unread,
      faded: faded,
      onTap: () => _openNotification(n),
    );
  }

  List<Widget> _section(
    String title,
    List<Widget> cards,
    Widget Function(Widget) fade,
  ) {
    if (cards.isEmpty) return const [];
    return [
      const SizedBox(height: TikumSpace.xl),
      fade(
        Semantics(header: true, child: Text(title, style: TikumText.title18)),
      ),
      const SizedBox(height: TikumSpace.sm),
      for (var i = 0; i < cards.length; i++) ...[
        if (i > 0) const SizedBox(height: TikumSpace.lg),
        fade(cards[i]),
      ],
    ];
  }

  /// A group whose cards leave it once answered: the card shows its answer,
  /// then folds away when the refetch drops it, and the cards below close the
  /// gap.
  Widget _answerSection(
    String title,
    List<(String id, Widget card)> cards,
    Widget Function(Widget) fade,
  ) => TikumAnimatedColumn(
    key: ValueKey(title),
    removeHold: TikumAnswerButtons.confirmHold,
    children: [
      if (cards.isNotEmpty)
        Column(
          key: const ValueKey('title'),
          mainAxisSize: MainAxisSize.min,
          // Full width: the column around it centres what's narrower.
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: TikumSpace.xl),
            fade(
              Semantics(
                header: true,
                child: Text(title, style: TikumText.title18),
              ),
            ),
          ],
        ),
      for (final (i, (id, card)) in cards.indexed)
        Padding(
          key: ValueKey(id),
          padding: EdgeInsets.only(top: i == 0 ? TikumSpace.sm : TikumSpace.lg),
          child: fade(card),
        ),
    ],
  );

  List<Widget> _newAndEarlier(
    Iterable<TikumNotification> notifications,
    Widget Function(Widget) fade,
  ) => [
    _answerSection('New', [
      for (final n in notifications)
        if (_isNew(n)) (n.id, _card(n)),
    ], fade),
    ..._section('Earlier', [
      for (final n in notifications)
        if (!_isNew(n)) _card(n),
    ], fade),
  ];

  List<Widget> _content(NotificationsTab data, FirstLoadReveal reveal) {
    // Headers and cards fade in top down on the tab's first load.
    var index = 0;
    Widget fade(Widget child) =>
        FirstLoadFadeIn(index: index++, reveal: reveal, child: child);
    if (data.isEmpty) {
      return [
        fade(
          const TikumEmptyState(
            icon: TikumIcons.bell,
            illustration: TikumIllustration.notifications,
            title: 'No notifications yet',
            body: 'Updates about your sessions and friends show up here',
          ),
        ),
      ];
    }
    if (data.tab == 'sessions') {
      return [
        // A ticket has no buttons: its tap opens the session, which shows the
        // fee and takes the answer. It grows into the full card once the one
        // above it is answered.
        _answerSection('Waiting for you', [
          for (final (i, n) in data.waiting.indexed)
            (
              n.id,
              TikumAnimatedSize(
                duration: TikumMotion.of(context, TikumMotion.medium),
                curve: TikumMotion.standard,
                alignment: Alignment.topCenter,
                child: i == 0 ? _actionCard(n) : _card(n),
              ),
            ),
        ], fade),
        ..._newAndEarlier(data.items, fade),
      ];
    }
    // Hide the actionable card during Undo. After the refresh the server
    // retains the notification as history, without Accept / Decline.
    final removed = ref.watch(removedProvider);
    final all = data.all.where(
      (n) =>
          !n.hasFriendRequestActions || !removed.contains(n.refs.friendshipId),
    );
    return _newAndEarlier(all, fade);
  }

  @override
  Widget build(BuildContext context) {
    final tab = _tabs[_tab];
    final async = ref.watch(notificationsProvider(tab));
    final data = async.value;
    if (data != null) {
      _waited.addAll([for (final n in data.needsAction) n.id]);
    }
    // Not on the device copy: it lacks what came since, which marking the
    // tab read would also mark.
    if (data != null &&
        data.tab == tab &&
        !ref.read(notificationsProvider(tab).notifier).showsCopy) {
      _markTabRead(data);
    }

    List<int?>? badges;
    if (data != null) {
      badges = [
        for (final t in _tabs)
          if (data.unreadIn(t) > 0 && t != tab) data.unreadIn(t) else null,
      ];
    }

    // The tab open first fades in on its first load, as does one opened
    // before its notifications came; one opened with them only slides in.
    final reveal = _reveals.putIfAbsent(
      tab,
      () => FirstLoadReveal(animate: _reveals.isEmpty || data == null),
    );
    if (data != null) reveal.shown();
    final body = data != null
        ? _content(data, reveal)
        : async.hasError
        ? [
            FirstLoadFadeIn(
              index: 0,
              reveal: reveal,
              child: TikumLoadError(
                title:
                    "Couldn't load your notifications. "
                    "Pull down to try again.",
                centered: false,
                retrying: async.isLoading,
                onRetry: () => ref.invalidate(notificationsProvider(tab)),
              ),
            ),
          ]
        : null;

    return Scaffold(
      appBar: const TikumPageHeader(title: 'Notifications'),
      // An infinite list: near the end (or when the first page doesn't fill
      // the screen) the next page is loaded with next_cursor
      // (architecture.md § Lists).
      body: NotificationListener<Notification>(
        onNotification: (n) {
          final metrics = switch (n) {
            ScrollNotification(:final metrics) => metrics,
            ScrollMetricsNotification(:final metrics) => metrics,
            _ => null,
          };
          if (metrics != null &&
              metrics.axis == Axis.vertical &&
              metrics.extentAfter < 300 &&
              data?.nextCursor != null) {
            ref.read(notificationsProvider(tab).notifier).loadMore();
          }
          return false;
        },
        // Pull to refresh (architecture.md § Data freshness).
        child: TikumPullToRefresh(
          hasContent: data != null,
          onRefresh: () => ref.refresh(notificationsProvider(tab).future),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: TikumInsets.page,
            children: [
              TikumSegmentedControl(
                segments: _tabLabels,
                selectedIndex: _tab,
                badges: badges,
                onChanged: (i) => setState(() => _tab = i),
              ),
              ...tabListChildren(
                tab: _tab,
                skeleton: const TikumRowsSkeleton(
                  TikumRowKind.notification,
                  title: true,
                ),
                children: body,
                fadeChild: false,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
