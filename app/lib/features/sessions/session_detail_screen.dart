import 'package:add_2_calendar/add_2_calendar.dart' as cal;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/format.dart';
import '../../core/models/models.dart' show Session;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/ticket.dart';
import '../chats/chat_navigation.dart';
import '../users/report_sheet.dart';
import '../users/user_widgets.dart' show TappableRow, openUserProfile;
import 'host_session_view.dart';
import 'location_screens.dart' show sessionLocationRow;

/// Session details, participant view (Figma 9a-9ab). A host sees
/// [HostSessionView] ("Your session", milestone 3) instead.
class SessionDetailScreen extends ConsumerWidget {
  const SessionDetailScreen({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Re-checks ongoing / past-deadline states every minute.
    ref.watch(minuteTickProvider);
    final async = ref.watch(sessionProvider(sessionId));
    final session = async.value;

    if (session != null && session.isHost) {
      return HostSessionView(
        session: session,
        onOptions: _optionsFor(context, ref, session),
      );
    }

    final Widget body;
    Widget? bottomBar;
    if (session != null) {
      body = _SessionDetailBody(session: session);
      bottomBar = _SessionActionBar(session: session);
    } else if (async.hasError) {
      body = const SingleChildScrollView(
        child: TikumEmptyState(
          icon: TikumIcons.alert,
          title: "Couldn't load this session",
        ),
      );
    } else {
      body = const Center(
        child: CircularProgressIndicator(color: TikumColors.accent),
      );
    }

    return Scaffold(
      appBar: TikumPageHeader(
        title: 'Session',
        actionIcon: TikumIcons.more,
        onAction: session == null ? null : _optionsFor(context, ref, session),
      ),
      body: body,
      bottomNavigationBar: bottomBar,
    );
  }
}

// ---------------------------------------------------------------- state

/// What the screen shows, derived from the session data.
enum _View {
  host,
  rescheduledOld,
  cancelled,
  ended,
  joined,
  requested,
  invited,
  invitationExpired,
  rejected,
  full,
  canJoin,
  closed,
}

_View _viewOf(Session s) {
  if (s.isHost) return _View.host;
  if (s.isRescheduled) return _View.rescheduledOld;
  if (s.isCancelled) return _View.cancelled;
  if (s.isEnded) return _View.ended;
  if (s.isJoined) return _View.joined;
  if (s.isPending) return _View.requested;
  if (s.isInvited) return _View.invited;
  // An expired invitation takes over only when the session can't be joined
  // the normal way; otherwise Join stays, with a short notice.
  final joinable = s.canJoin && (!s.isFriendOnly || s.host.isFriend);
  if (s.hasExpiredInvitation && !joinable) {
    return _View.invitationExpired;
  }
  if (s.isRejected) return _View.rejected;
  if (s.isFull) return _View.full;
  if (s.canJoin) return _View.canJoin;
  return _View.closed;
}

bool _invitedByReschedule(Session s) =>
    s.myInvitation != null &&
    s.myInvitation!.isFromReschedule &&
    s.rescheduledFrom != null;

/// The invitation's valid-until moment (= the confirmation deadline).
DateTime _validUntil(Session s) =>
    s.myInvitation?.validUntil ?? s.confirmationDeadline;

String? _privacyLabel(Session s) => switch (s.privacy) {
  'request' => 'REQUEST TO JOIN',
  'open' => 'OPEN',
  'friend_only' => 'FRIENDS ONLY',
  _ => null,
};

List<(String, TikumTagStyle)> _tags(Session s, _View v) {
  final String? status = switch (v) {
    _View.host => 'HOST',
    _View.rescheduledOld => s.isReplaced ? 'REPLACED' : 'RESCHEDULED',
    _View.cancelled => 'CANCELLED',
    _View.ended => s.isJoined ? 'JOINED' : null,
    _View.joined => 'JOINED',
    _View.requested => 'REQUESTED',
    _View.invited => 'INVITED',
    _View.invitationExpired => 'EXPIRED',
    _ => null,
  };

  final String? second;
  if (v == _View.rescheduledOld || v == _View.cancelled) {
    second = null;
  } else if (v == _View.ended) {
    second = 'ENDED';
  } else if ((v == _View.joined || v == _View.host) &&
      (s.isConfirmed || s.isPastDeadline)) {
    second = 'CONFIRMED';
  } else {
    second = _privacyLabel(s);
  }

  return [
    if (status != null) (status, TikumTagStyle.strong),
    if (second != null) (second, TikumTagStyle.outline),
  ];
}

String _calendarDetail(Session s, _View v) {
  if (v == _View.rescheduledOld) return rescheduledLabel(s);
  if (v == _View.cancelled) return 'Cancelled';
  if (v == _View.ended) return 'Ended at ${timeLabel(s.endTime)}';
  if ((v == _View.invited || v == _View.invitationExpired) &&
      _invitedByReschedule(s)) {
    return 'Was ${dayTimeLabel(s.rescheduledFrom!.startTime)}';
  }
  if (s.isPastDeadline) {
    return 'Deadline was ${dayTimeLabel(s.confirmationDeadline)}';
  }
  return 'Deadline: ${dayTimeLabel(s.confirmationDeadline)}';
}

String _venueDetail(Session s) {
  final km = s.distanceKm;
  if (km == null || s.isInactive) return s.area.nameWithCity;
  return '${s.area.nameWithCity} · ${distanceLabel(km)}';
}

/// "Running" for "Morning Run 5K" (matched against the category's
/// activities), else the category label.
String _activityName(Session s) {
  final activities = s.category.activities;
  if (activities != null) {
    final words = s.name
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .where((w) => w.length >= 3)
        .toList();
    for (final raw in activities.split(',')) {
      final activity = raw.trim().replaceAll('.', '');
      if (activity.length < 3) continue;
      final stem = activity.substring(0, 3).toLowerCase();
      if (words.any((w) => w.startsWith(stem))) return activity;
    }
  }
  return s.categoryLabel;
}

String _others(int n) => n == 1 ? '1 other' : '$n others';

String _joinNames(List<String> names) {
  if (names.length <= 1) return names.join();
  return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

/// Caption beside the participant avatars.
String _participantsCaption(Session s) {
  final String text;
  final hostFirst = s.host.firstName;
  // friends_going includes the host when they are a friend; the host has
  // their own line below.
  final friendNames = [
    for (final p in s.friendsGoing)
      if (p.id != s.host.id) p.firstName,
  ];
  final friendCount = s.friendsGoingCount - (s.host.isFriend ? 1 : 0);
  if (s.isJoined || s.isHost) {
    final names = <String>['You'];
    final hostGoing =
        !s.isHost && s.participantsPreview.any((p) => p.id == s.host.id);
    if (hostGoing) names.add(hostFirst);
    final others = s.joinedCount - names.length;
    if (others > 0) {
      text = '${names.join(', ')} and ${_others(others)}';
    } else if (names.length > 1) {
      text = _joinNames(names);
    } else {
      text = 'Only you so far';
    }
  } else if (friendNames.isNotEmpty) {
    final extra = friendCount - friendNames.length;
    final names = extra > 0
        ? '${friendNames.join(', ')} +$extra'
        : _joinNames(friendNames);
    text = friendNames.length == 1 && extra <= 0
        ? '$names (friend) is going'
        : '$names (friends) are going';
  } else if (s.host.isFriend &&
      s.participantsPreview.any((p) => p.id == s.host.id)) {
    final others = s.joinedCount - 1;
    text = others > 0
        ? '$hostFirst and ${_others(others)}'
        : '$hostFirst is going';
  } else {
    text = 'No friends are going yet';
  }

  final reserved = s.reservedSlots;
  if (reserved <= 0) return text;
  return '$text · $reserved reserved ${reserved == 1 ? 'spot' : 'spots'}';
}

final List<Color> _avatarPalette = [
  for (final slug in const [
    'sports',
    'games',
    'automotive',
    'food_drinks',
    'entertainment',
    'creative_learning',
    'others',
  ])
    TikumColors.category(slug),
  TikumColors.accent,
];

Color _avatarColor(String userId) {
  var hash = 0;
  for (final unit in userId.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return _avatarPalette[hash % _avatarPalette.length];
}

// ---------------------------------------------------------------- actions

/// Runs [action] and shows [message] as a toast, or the API error.
Future<void> _run(
  BuildContext context,
  Future<Object?> Function() action,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
}) => runOnce(() async {
  try {
    await action();
    if (!context.mounted) return;
    showTikumToast(
      context,
      message,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  } on TikumApiException catch (e) {
    if (!context.mounted) return;
    showTikumToast(context, e.message);
  }
});

void _toast(BuildContext context, String message) =>
    showTikumToast(context, message);

/// Join and Request to join open [_JoinConfirmScreen] first.
void _openJoinConfirm(BuildContext context, Session s) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (_) => _JoinConfirmScreen(s.id)));

void _cancelRequest(BuildContext context, SessionActions actions, Session s) {
  _run(context, () => actions.leave(s.id), 'Request cancelled');
}

void _accept(BuildContext context, SessionActions actions, Session s) {
  final invitation = s.myInvitation;
  if (invitation == null) return;
  _run(
    context,
    () => actions.respondToInvitation(invitation.id, 'accepted', s.id),
    'You joined ${s.name}',
  );
}

void _decline(BuildContext context, SessionActions actions, Session s) {
  final invitation = s.myInvitation;
  if (invitation == null) return;
  _run(
    context,
    () => actions.respondToInvitation(invitation.id, 'declined', s.id),
    'Invitation declined',
    actionLabel: 'Undo',
    onAction: () {
      // Undo re-opens the invitation.
      actions
          .respondToInvitation(invitation.id, 'pending', s.id)
          .catchError((Object _) => s);
    },
  );
}

Future<void> _confirmLeave(BuildContext context, Session s) async {
  final left = await showTikumDialog<bool>(
    context,
    builder: (_) => _LeaveSessionDialog(session: s),
  );
  if (left == true && context.mounted) {
    showTikumToast(context, 'You left ${s.name}');
  }
}

/// "Leave `<name>`?" with a required reason for the host, like
/// [CancelSessionDialog]. Pops true once left.
class _LeaveSessionDialog extends ConsumerStatefulWidget {
  const _LeaveSessionDialog({required this.session});

  final Session session;

  @override
  ConsumerState<_LeaveSessionDialog> createState() =>
      _LeaveSessionDialogState();
}

class _LeaveSessionDialogState extends ConsumerState<_LeaveSessionDialog> {
  final TextEditingController _reason = TextEditingController();
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final reason = _reason.text.trim();
    final error = reason.isEmpty
        ? 'Add a reason for the host.'
        : reason.length > 300
        ? 'Keep it to 300 characters.'
        : null;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() => _saving = true);
    try {
      await ref
          .read(sessionActionsProvider)
          .leave(widget.session.id, reason: reason);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    Widget? summary;
    if (s.isSplitTotal) {
      final before = currentSplitShare(s);
      final after = currentSplitShare(s, joinedCount: s.joinedCount - 1);
      if (after != before) {
        summary = TikumFeeSummary(
          label: 'Price rises for the others',
          amount:
              '${formatRupiahShort(before)} → ${formatRupiahShort(after)} / person',
        );
      }
    }

    return TikumDialog(
      title: 'Leave ${s.name}?',
      body: s.isPastDeadline
          ? 'Leaving now counts as an absence on your attendance record.'
          : s.isRequestPrivacy
          ? "You'd need to request again to rejoin."
          : "You can join again before the deadline if there's space.",
      cancelLabel: 'Stay',
      confirmLabel: 'Leave',
      onConfirm: _saving ? null : _submit,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          ?summary,
          TikumTextField(
            label: 'Reason',
            hint: 'Tell the host why',
            controller: _reason,
            errorText: _error,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
        ],
      ),
    );
  }
}

/// The host can cancel until the start, not once cancelled or rescheduled
/// (sessions.md § POST /sessions/{id}/cancel).
bool hostCanCancel(Session s) =>
    s.isHost && !s.isDraft && !s.isInactive && !s.isOngoing && !s.isEnded;

/// The options sheet's rows (app-structure.md § Session details, Options).
/// [close] closes the sheet before each action runs.
List<Widget> _optionRows(
  BuildContext context,
  WidgetRef ref,
  Session s,
  VoidCallback close,
) {
  VoidCallback then(VoidCallback action) => () {
    close();
    action();
  };
  return [
    if ((s.isHost || s.isJoined) && !s.isInactive && !s.isEnded)
      TikumSheetActionRow(
        icon: TikumIcons.calendar,
        label: 'Add to calendar',
        onTap: then(() => _addToCalendar(context, s)),
      ),
    if (!s.isFriendOnly) ...[
      TikumSheetActionRow(
        icon: TikumIcons.link,
        label: 'Share invite link',
        onTap: then(() => _shareInvite(context, s)),
      ),
      TikumSheetActionRow(
        icon: TikumIcons.copy,
        label: 'Copy invite link',
        onTap: then(() => _copyInvite(context, s)),
      ),
    ],
    if (hostCanCancel(s))
      TikumSheetActionRow(
        icon: TikumIcons.x,
        label: 'Cancel session',
        tone: TikumTone.alert,
        onTap: then(() => showCancelSessionDialog(context, s)),
      ),
    if (!s.isHost)
      TikumSheetActionRow(
        icon: TikumIcons.flag,
        label: 'Report session',
        tone: TikumTone.alert,
        onTap: then(
          () => showReportSheet(
            context,
            ref,
            target: ReportTarget.session(
              sessionId: s.id,
              name: s.host.firstName,
            ),
          ),
        ),
      ),
  ];
}

/// Opens the options sheet; null (no `more` action) when it would be empty.
VoidCallback? _optionsFor(BuildContext context, WidgetRef ref, Session s) {
  if (_optionRows(context, ref, s, () {}).isEmpty) return null;
  return () => showTikumSheet<void>(
    context,
    builder: (sheetContext) => TikumSheet(
      children: _optionRows(
        context,
        ref,
        s,
        () => Navigator.of(sheetContext).pop(),
      ),
    ),
  );
}

Future<void> _addToCalendar(BuildContext context, Session s) async {
  final event = cal.Event(
    title: s.name,
    description: s.isFriendOnly
        ? 'Tikum session hosted by ${s.host.firstName}.'
        : 'Tikum session hosted by ${s.host.firstName}.\n${inviteLink(s)}',
    location: '${s.placeName}, ${s.address}',
    startDate: s.startTime,
    endDate: s.endTime,
  );
  // false when no calendar app takes the insert intent.
  final opened = await cal.Add2Calendar.addEvent2Cal(event)
      .catchError((Object _) => false);
  if (!opened && context.mounted) {
    _toast(context, "Couldn't open the calendar");
  }
}

Future<void> _shareInvite(BuildContext context, Session s) async {
  final text =
      '${s.name} · ${dayTimeLabel(s.startTime)} · ${s.placeName} '
      '${inviteLink(s)}';
  try {
    await SharePlus.instance.share(ShareParams(text: text));
  } catch (_) {
    if (context.mounted) _toast(context, "Couldn't open the share sheet");
  }
}

Future<void> _copyInvite(BuildContext context, Session s) async {
  await Clipboard.setData(ClipboardData(text: inviteLink(s)));
  if (context.mounted) _toast(context, 'Invite link copied');
}

void _openSession(BuildContext context, String id) =>
    context.push('/session/$id');

// ---------------------------------------------------------------- body

class _SessionDetailBody extends ConsumerWidget {
  const _SessionDetailBody({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = session;
    final v = _viewOf(s);
    final me = ref.watch(meProvider).value;

    // A replaced session's banner names the new values ("Dimas changed the
    // venue to GOR Cilandak."), so it reads the replacement.
    final to = s.rescheduledTo;
    final replacement = (to != null && s.isReplaced)
        ? ref.watch(sessionProvider(to.id)).value
        : null;

    final hideDetails = v == _View.invited && _invitedByReschedule(s);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          ..._topNotices(context, s, v, replacement),
          _ticket(context, s, v),
          TikumFeeSummary(
            label: feeSummaryLabel(s),
            amount: feeSummaryAmount(s),
            detail: feeSummaryDetail(s),
          ),
          if (!hideDetails) ...[_participants(context, s, me?.id), _about(s)],
          ..._bottomNotices(
            s,
            v,
            me?.attendedCount,
            me?.attendanceRecordedCount,
          ),
          if (!s.isHost)
            Align(
              alignment: Alignment.centerLeft,
              child: TikumTextButton(
                label: 'Report host',
                icon: TikumIcons.flag,
                tone: TikumTone.alert,
                onPressed: () => showReportSheet(
                  context,
                  ref,
                  target: ReportTarget.host(
                    userId: s.host.id,
                    name: s.host.firstName,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _topNotices(
    BuildContext context,
    Session s,
    _View v,
    Session? replacement,
  ) {
    final host = s.host.firstName;
    final from = s.rescheduledFrom;

    switch (v) {
      case _View.joined:
        if (from == null) return const [];
        return [
          Align(
            alignment: Alignment.centerLeft,
            child: TikumTextButton(
              label: s.isReplacement
                  ? 'Replaces an earlier session  ›'
                  : 'Rescheduled from ${dayLabel(from.startTime)}  ›',
              onPressed: () => _openSession(context, from.id),
            ),
          ),
        ];
      case _View.invited:
      case _View.invitationExpired:
        if (_invitedByReschedule(s)) {
          // This is the new session: its replacement_changes compare it
          // with the one it replaced.
          final replaced = s.isReplacement;
          return [
            TikumNotice(
              tone: TikumTone.neutral,
              icon: TikumIcons.repeat,
              title: replaced
                  ? '$host changed this session'
                  : '$host rescheduled this session',
              body: replaced
                  ? replacementNote(host, s.replacementChanges, s)
                  : "${dayLabel(from!.startTime)} didn't reach the minimum "
                        'of ${s.minParticipants} people.',
              linkLabel: 'View old session ›',
              onLink: () => _openSession(context, from!.id),
            ),
          ];
        }
        if (v == _View.invited) {
          final invitation = s.myInvitation!;
          final inviter = invitation.invitedBy?.firstName ?? host;
          final until = invitation.validUntil ?? s.confirmationDeadline;
          return [
            TikumNotice(
              tone: TikumTone.neutral,
              icon: TikumIcons.mail,
              title: '$inviter invited you',
              body:
                  'Invitation valid until ${dayTimeLabel(until)} or until '
                  'the session is full.',
            ),
          ];
        }
        return const [];
      case _View.rescheduledOld:
        final to = s.rescheduledTo;
        return [
          TikumNotice(
            tone: TikumTone.neutral,
            icon: TikumIcons.repeat,
            title: s.isReplaced
                ? 'This session was replaced'
                : 'This session was rescheduled',
            body: s.isReplaced
                ? replacementNote(host, s.replacementChanges, replacement)
                : "${dayLabel(s.startTime)} didn't reach the minimum of "
                      '${s.minParticipants} people.',
            linkLabel: to == null ? null : 'View new session',
            onLink: to == null ? null : () => _openSession(context, to.id),
          ),
        ];
      case _View.cancelled:
        final reason = cancelReasonLabel(s);
        return [
          TikumNotice(
            title: 'This session was cancelled',
            body: reason == null
                ? 'The host cancelled it.'
                : reasonLine(reason),
          ),
        ];
      case _View.rejected:
        return [
          TikumNotice(
            title: '$host declined your request',
            body: 'Look for another ${_activityName(s)} session.',
          ),
        ];
      case _View.canJoin:
        if (!s.hasExpiredInvitation) return const [];
        return const [
          TikumNotice(
            tone: TikumTone.neutral,
            icon: TikumIcons.mail,
            title: 'Your invitation expired',
          ),
        ];
      case _View.full:
        return [
          TikumNotice(
            title: "This session is full, so you can't join",
            body:
                'All ${s.maxParticipants} spots are taken. Look for another '
                '${_activityName(s)} session, or check back if someone '
                'leaves.',
          ),
        ];
      default:
        return const [];
    }
  }

  List<Widget> _bottomNotices(
    Session s,
    _View v,
    int? attended,
    int? recorded,
  ) {
    final host = s.host.firstName;

    TikumNotice neutral(TikumIcons icon, String title, String body) =>
        TikumNotice(
          tone: TikumTone.neutral,
          icon: icon,
          title: title,
          body: body,
        );

    TikumNotice? privacyNotice() {
      if (s.isRequestPrivacy) {
        final stats = (attended != null && recorded != null)
            ? ' ($attended of $recorded)'
            : '';
        return neutral(
          TikumIcons.shieldCheck,
          'The host reviews requests',
          '$host will see your profile and attendance$stats.',
        );
      }
      return neutral(
        TikumIcons.info,
        s.isFriendOnly ? 'Friends-only session' : 'Open session',
        'You can leave until the session starts.',
      );
    }

    final TikumNotice? notice = switch (v) {
      _View.joined when !s.canLeave => neutral(
        TikumIcons.lock,
        'Leaving is closed',
        "Contact the host if you can't make it.",
      ),
      _View.joined when !s.isPastDeadline => neutral(
        TikumIcons.clock,
        'Confirmation deadline: ${dayTimeLabel(s.confirmationDeadline)}',
        'You can leave until the session starts.',
      ),
      _View.requested => neutral(
        TikumIcons.send,
        'Request sent',
        "You'll be notified when $host answers.",
      ),
      _View.canJoin => privacyNotice(),
      _View.invited =>
        _invitedByReschedule(s)
            ? neutral(
                TikumIcons.clock,
                'Invitation valid until ${dayTimeLabel(_validUntil(s))}',
                'Or until the session is full.',
              )
            : (s.isRequestPrivacy ? null : privacyNotice()),
      _View.invitationExpired => TikumNotice(
        title: 'This invitation has expired',
        body:
            'It was valid until ${dayTimeLabel(_validUntil(s))}. '
            'Ask $host to invite you again, or find another session.',
      ),
      _View.ended => neutral(
        TikumIcons.check,
        'This session has ended',
        'It took place on ${sessionRangeLabel(s)}.',
      ),
      _View.closed => neutral(
        TikumIcons.lock,
        'Joining is closed',
        'The confirmation deadline has passed.',
      ),
      _ => null,
    };
    return [?notice];
  }

  Widget _ticket(BuildContext context, Session s, _View v) {
    return TikumSessionTicket(
      categoryName: s.categoryLabel,
      categoryColor: TikumColors.category(s.category.slug),
      whenLabel: ticketWhenLabel(s.startTime),
      title: s.name,
      imagePath: s.coverImage,
      tags: _tags(s, v),
      infoRows: [
        TikumInfoRow(
          icon: TikumIcons.calendar,
          title: sessionRangeLabel(s),
          detail: _calendarDetail(s, v),
        ),
        sessionLocationRow(s, areaLine: _venueDetail(s)),
        TikumInfoRow(
          icon: TikumIcons.user,
          title: hostedByLabel(s),
          detail: hostStatsLabel(s),
          onTap: s.isHost ? null : () => openUserProfile(context, s.host.id),
        ),
      ],
      filled: s.takenCount,
      max: s.maxParticipants,
      slotCaption: slotsCaption(s),
    );
  }

  /// Opens the full list: anyone who can see the session sees who joined
  /// (participation.md § GET /sessions/{id}/participants).
  Widget _participants(BuildContext context, Session s, String? meId) {
    final selfColor = TikumColors.category('creative_learning');
    final preview = s.participantsPreview;
    final extra = s.joinedCount - preview.length;
    return Semantics(
      container: true,
      button: true,
      label: 'See all participants',
      child: TappableRow(
        onTap: () => context.push('/session/${s.id}/participants'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            TikumSectionTitle(
              'Participants',
              count: '${s.takenCount}/${s.maxParticipants}',
            ),
            Row(
              children: [
                Expanded(
                  child: TikumParticipantsStrip(
                    avatars: [
                      for (final p in preview)
                        (
                          p.initials,
                          p.id == meId ? selfColor : _avatarColor(p.id),
                        ),
                    ],
                    extraCount: extra > 0 ? extra : 0,
                    caption: _participantsCaption(s),
                  ),
                ),
                const SizedBox(width: 8),
                TikumIcon(
                  TikumIcons.chevronRight,
                  size: 18,
                  color: context.colors.inkMuted,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _about(Session s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        const TikumSectionTitle('About'),
        Text(s.description, style: TikumText.body14),
      ],
    );
  }
}

// ---------------------------------------------------------------- action bar

class _SessionActionBar extends ConsumerWidget {
  const _SessionActionBar({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = session;
    final actions = ref.read(sessionActionsProvider);
    void chat() => openSessionChat(context, ref, s.id);
    void contactHost() => openDirectChat(context, ref, s.host.id);

    switch (_viewOf(s)) {
      case _View.host:
        return TikumActionBar(
          secondaryLabel: 'Chat',
          onSecondary: chat,
          primaryLabel: 'Manage',
          onPrimary: () => _toast(context, 'Host tools come in milestone 3'),
        );
      // The session chat is for members (UC-08 alternate flow 2a), so a
      // non-member of a session that won't take place gets no action bar.
      case _View.rescheduledOld:
      case _View.cancelled:
        if (!s.isJoined) return const SizedBox.shrink();
        return TikumActionBar(
          primaryLabel: 'View chat (read-only)',
          onPrimary: chat,
        );
      case _View.ended:
        if (!s.isJoined) {
          return TikumActionBar(
            primaryLabel: 'Contact host',
            onPrimary: contactHost,
          );
        }
        return TikumActionBar(
          secondaryLabel: 'Chat',
          onSecondary: chat,
          primaryLabel: 'Contact host',
          onPrimary: contactHost,
        );
      case _View.joined:
        if (s.canLeave) {
          return TikumActionBar(
            secondaryLabel: 'Chat',
            onSecondary: chat,
            primaryLabel: 'Leave session',
            onPrimary: () => _confirmLeave(context, s),
          );
        }
        return TikumActionBar(
          secondaryLabel: 'Chat',
          onSecondary: chat,
          primaryLabel: 'Contact host',
          onPrimary: contactHost,
        );
      case _View.requested:
        return TikumActionBar(
          primaryLabel: 'Cancel request',
          onPrimary: s.canLeave
              ? () => _cancelRequest(context, actions, s)
              : null,
        );
      case _View.invited:
        return TikumActionBar(
          secondaryLabel: 'Decline',
          onSecondary: () => _decline(context, actions, s),
          primaryLabel: 'Accept & join',
          onPrimary: () => _accept(context, actions, s),
        );
      case _View.invitationExpired:
      case _View.rejected:
        return TikumActionBar(
          primaryLabel: 'Find other sessions',
          onPrimary: () => context.go('/discover'),
        );
      case _View.full:
        return const TikumActionBar(primaryLabel: 'Full', onPrimary: null);
      case _View.canJoin:
        return TikumActionBar(
          primaryLabel: s.isRequestPrivacy
              ? 'Request to join'
              : joinButtonLabel(s),
          onPrimary: () => _openJoinConfirm(context, s),
        );
      case _View.closed:
        return const TikumActionBar(
          primaryLabel: 'Joining is closed',
          onPrimary: null,
        );
    }
  }
}

// ---------------------------------------------------------------- join

/// Join confirmation (app-structure.md § Session page, Join): what the user
/// joins and what it costs, before POST /sessions/{id}/join. Back joins
/// nothing. An invitation's Accept & join skips it.
class _JoinConfirmScreen extends ConsumerWidget {
  const _JoinConfirmScreen(this.sessionId);

  final String sessionId;

  Future<void> _confirm(BuildContext context, WidgetRef ref, Session s) =>
      runOnce(() async {
        try {
          await ref.read(sessionActionsProvider).join(s.id);
          if (!context.mounted) return;
          showTikumToast(
            context,
            s.isRequestPrivacy ? 'Request sent' : 'You joined ${s.name}',
          );
          Navigator.of(context).pop();
        } on TikumApiException catch (e) {
          if (context.mounted) showTikumToast(context, e.message);
        }
      });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider(sessionId)).value;
    final request = s?.isRequestPrivacy ?? false;
    // Split total: the share once the user is one more participant.
    final joinShare = s != null && s.isSplitTotal
        ? currentSplitShare(s, joinedCount: s.joinedCount + 1)
        : null;
    return Scaffold(
      appBar: TikumPageHeader(
        title: request ? 'Request to join' : 'Join session',
      ),
      body: s == null
          ? const Center(
              child: CircularProgressIndicator(color: TikumColors.accent),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 14,
                children: [
                  Text(s.name, style: TikumText.title20),
                  TikumInfoRow(
                    icon: TikumIcons.calendar,
                    title: sessionRangeLabel(s),
                    detail: 'Deadline: ${dayTimeLabel(s.confirmationDeadline)}',
                  ),
                  sessionLocationRow(s, areaLine: _venueDetail(s)),
                  TikumFeeSummary(
                    label: joinShare == null
                        ? feeSummaryLabel(s)
                        : 'Your share once you join',
                    amount: joinShare == null
                        ? feeSummaryAmount(s)
                        : '${formatRupiahShort(joinShare)} / person',
                    detail: feeSummaryDetail(s),
                  ),
                  if (request)
                    TikumNotice(
                      tone: TikumTone.neutral,
                      icon: TikumIcons.shieldCheck,
                      title: 'The host reviews requests',
                      body:
                          '${s.host.firstName} sees your profile and '
                          'attendance, and answers before the deadline.',
                    ),
                ],
              ),
            ),
      bottomNavigationBar: TikumActionBar(
        primaryLabel: request ? 'Send request' : 'Join session',
        onPrimary: s != null && s.canJoin
            ? () => _confirm(context, ref, s)
            : null,
      ),
    );
  }
}
