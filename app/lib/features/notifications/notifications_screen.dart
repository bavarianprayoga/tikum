import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart'
    show NeedsActionItem, NotificationsTab, Session, TikumNotification;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/profile_widgets.dart';
import '../participants/participant_avatars.dart';
import '../sessions/host_session_view.dart'
    show showCancelSessionDialog, showRescheduleSheet;
import '../users/user_widgets.dart';

const List<String> _tabs = ['sessions', 'friends', 'system'];
const List<String> _tabLabels = ['Sessions', 'Friends', 'System'];

/// Notifications (Figma 3a Sessions, 3b / 3d Friends and System): unread
/// badges per tab, "Needs your action" cards, New / Earlier groups. Opening
/// a tab marks its notifications read; the unread dots stay visible until
/// the screen is left.
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key, this.initialTab = 0});

  /// 0 Sessions, 1 Friends, 2 System.
  final int initialTab;

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  late int _tab = widget.initialTab.clamp(0, _tabs.length - 1).toInt();

  /// Ids that were unread when they were first shown (dots stay on).
  final Set<String> _seenUnread = {};

  /// Tabs already marked read during this visit.
  final Set<String> _markedTabs = {};

  bool _unread(String id, bool isRead) => !isRead || _seenUnread.contains(id);

  void _markTabRead(NotificationsTab data) {
    if (_markedTabs.contains(data.tab)) return;
    _markedTabs.add(data.tab);
    final ids = <String>[
      for (final a in data.needsAction)
        if (!a.isRead) a.notificationId,
      for (final n in [...data.newItems, ...data.earlier])
        if (!n.isRead) n.id,
    ];
    if (ids.isEmpty) return;
    _seenUnread.addAll(ids);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(notificationActionsProvider)
          .markAllRead(ids)
          .catchError((Object _) {});
    });
  }

  void _markRead(String id, bool isRead) {
    if (isRead) return;
    ref
        .read(notificationActionsProvider)
        .markRead(id)
        .then<void>((_) {}, onError: (Object _) {});
  }

  void _openSession(String sessionId) => context.push('/session/$sessionId');

  // ------------------------------------------------------------ actions

  Future<void> _hostAction(NeedsActionItem item, {required bool cancel}) async {
    final Session s = item.session;
    _markRead(item.notificationId, item.isRead);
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

  void _declineInvitation(NeedsActionItem item) {
    final invitationId = item.invitationId;
    if (invitationId == null) return;
    final actions = ref.read(sessionActionsProvider);
    final s = item.session;
    _markRead(item.notificationId, item.isRead);
    runWithToast(
      context,
      () => actions.respondToInvitation(invitationId, 'declined', s.id),
      message: 'Invitation declined',
      actionLabel: 'Undo',
      onAction: () {
        actions
            .respondToInvitation(invitationId, 'pending', s.id)
            .catchError((Object _) => s);
      },
    );
  }

  void _acceptInvitation(NeedsActionItem item) {
    final invitationId = item.invitationId;
    if (invitationId == null) return;
    final s = item.session;
    _markRead(item.notificationId, item.isRead);
    runWithToast(
      context,
      () => ref
          .read(sessionActionsProvider)
          .respondToInvitation(invitationId, 'accepted', s.id),
      message: 'You joined ${s.name}',
    );
  }

  void _declineFriend(TikumNotification n) {
    final requestId = n.friendRequestId;
    if (requestId == null) return;
    final social = ref.read(socialActionsProvider);
    Map<String, Object?>? row;
    runWithToast(
      context,
      () async => row = await social.declineOrRemoveFriend(requestId),
      message: 'Friend request declined',
      actionLabel: 'Undo',
      onAction: () {
        final deleted = row;
        if (deleted != null) {
          social.restoreFriendship(deleted).catchError((Object _) {});
        }
      },
    );
  }

  void _acceptFriend(TikumNotification n) {
    final requestId = n.friendRequestId;
    if (requestId == null) return;
    final name = n.actor?.firstName ?? n.title;
    runWithToast(
      context,
      () => ref.read(socialActionsProvider).acceptFriend(requestId),
      message: 'You and $name are now friends',
    );
  }

  void _openNotification(TikumNotification n) {
    _markRead(n.id, n.isRead);
    final sessionId = n.sessionId;
    if (sessionId != null) {
      _openSession(sessionId);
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
        showTikumToast(context, 'The full terms open on tikum.app');
      default:
        break;
    }
  }

  // ------------------------------------------------------------ cards

  Widget _actionCard(NeedsActionItem item) {
    final s = item.session;
    final km = s.distanceKm;
    final location = [
      s.placeName,
      if (km != null) distanceLabel(km),
      s.area.name,
    ].join(' · ');
    final underMinimum = item.isUnderMinimum;
    return TikumActionCard(
      key: ValueKey('action-${item.notificationId}'),
      categoryName: s.categoryLabel,
      categoryColor: TikumColors.category(s.category.slug),
      whenLabel: cardWhenLabel(s.startTime),
      title: s.name,
      time: notificationAgoLabel(item.sentAt),
      unread: _unread(item.notificationId, item.isRead),
      message: item.message,
      locationLine: location,
      feeLabel: feeShort(s),
      filled: s.takenCount,
      max: s.maxParticipants,
      minLabel: 'min ${s.minParticipants}',
      note: item.note,
      secondaryLabel: underMinimum ? 'Cancel session' : 'Decline',
      onSecondary: underMinimum
          ? () => _hostAction(item, cancel: true)
          : () => _declineInvitation(item),
      primaryLabel: underMinimum ? 'Reschedule' : 'Accept & join',
      onPrimary: underMinimum
          ? () => _hostAction(item, cancel: false)
          : () => _acceptInvitation(item),
      onTap: () {
        _markRead(item.notificationId, item.isRead);
        _openSession(s.id);
      },
    );
  }

  static TikumIcons _systemIcon(String type) => switch (type) {
    'report_reviewed' => TikumIcons.shieldCheck,
    'password_changed' => TikumIcons.key,
    'message_request_removed' => TikumIcons.shieldX,
    'terms_updated' => TikumIcons.fileText,
    _ => TikumIcons.info,
  };

  Widget _card(TikumNotification n) {
    final time = notificationAgoLabel(n.sentAt);
    final unread = _unread(n.id, n.isRead);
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
        title: n.title,
        time: time,
        message: n.content,
        detail: n.detail,
        unread: unread,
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
      onTap: () => _openNotification(n),
    );
  }

  List<Widget> _section(String title, List<Widget> cards) {
    if (cards.isEmpty) return const [];
    return [
      const SizedBox(height: 20),
      Semantics(
        header: true,
        child: Text(title, style: TikumText.title18),
      ),
      const SizedBox(height: 10),
      for (var i = 0; i < cards.length; i++) ...[
        if (i > 0) const SizedBox(height: 10),
        cards[i],
      ],
    ];
  }

  List<Widget> _content(NotificationsTab data) {
    if (data.isEmpty) {
      return const [
        TikumEmptyState(
          icon: TikumIcons.bell,
          title: 'No notifications yet',
          body: 'Updates about your sessions and friends show up here.',
        ),
      ];
    }
    if (data.tab == 'sessions') {
      return [
        ..._section('Needs your action', [
          for (final a in data.needsAction) _actionCard(a),
        ]),
        ..._section('Earlier', [
          for (final n in [...data.newItems, ...data.earlier]) _card(n),
        ]),
      ];
    }
    return [
      ..._section('New', [for (final n in data.newItems) _card(n)]),
      ..._section('Earlier', [for (final n in data.earlier) _card(n)]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final tab = _tabs[_tab];
    final async = ref.watch(notificationsProvider(tab));
    final data = async.value;
    if (data != null && data.tab == tab) _markTabRead(data);

    List<int?>? badges;
    if (data != null) {
      badges = [
        for (final t in _tabs)
          if (data.unreadIn(t) > 0 && t != tab) data.unreadIn(t) else null,
      ];
    }

    final List<Widget> body;
    if (data != null) {
      body = _content(data);
    } else if (async.hasError) {
      body = const [
        TikumEmptyState(
          icon: TikumIcons.alert,
          title: "Couldn't load your notifications",
        ),
      ];
    } else {
      body = const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: Center(
            child: CircularProgressIndicator(color: TikumColors.accent),
          ),
        ),
      ];
    }

    return Scaffold(
      appBar: const TikumPageHeader(title: 'Notifications'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          TikumSegmentedControl(
            segments: _tabLabels,
            selectedIndex: _tab,
            badges: badges,
            onChanged: (i) => setState(() => _tab = i),
          ),
          ...body,
        ],
      ),
    );
  }
}
