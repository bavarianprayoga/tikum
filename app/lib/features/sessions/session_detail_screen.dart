import 'package:add_2_calendar/add_2_calendar.dart' as cal;
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/copy_feedback.dart';
import '../../core/format.dart';
import '../../core/models/models.dart' show Session;
import '../../core/motion.dart';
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

/// What `openSession` passes to `/session/:id`: the session as the list
/// showed it, so the details draw at once, and the cover's [Hero] tag.
class SessionRouteExtra {
  const SessionRouteExtra({required this.session, this.heroTag});

  final Session session;
  final String? heroTag;
}

/// Session details, participant view (Figma 9a-9ab). A host sees
/// [HostSessionView] ("Your session", milestone 3) instead.
///
/// [initial] (the list's copy of the session) is shown until the session
/// loads, so the cover [Hero] tagged [heroTag] has somewhere to land; a
/// link opens without it and shows the spinner.
class SessionDetailScreen extends ConsumerStatefulWidget {
  const SessionDetailScreen({
    super.key,
    required this.sessionId,
    this.initial,
    this.heroTag,
  });

  /// The details for `/session/:id`; [extra] is the route's extra (a
  /// [SessionRouteExtra] from `openSession`, or null from a link).
  factory SessionDetailScreen.route(String sessionId, Object? extra) {
    final from = extra is SessionRouteExtra && extra.session.id == sessionId
        ? extra
        : null;
    return SessionDetailScreen(
      sessionId: sessionId,
      initial: from?.session,
      heroTag: from?.heroTag,
    );
  }

  final String sessionId;
  final Session? initial;
  final String? heroTag;

  @override
  ConsumerState<SessionDetailScreen> createState() =>
      _SessionDetailScreenState();
}

class _SessionDetailScreenState extends ConsumerState<SessionDetailScreen> {
  @override
  void initState() {
    super.initState();
    // A visit after an earlier one loads the session again, showing the
    // copy meanwhile: another member's change (an approval, the host's
    // edit) never reached it. A first visit loads it anyway.
    if (ref.read(sessionProvider(widget.sessionId).exists)) {
      Future.microtask(() {
        if (mounted) ref.invalidate(sessionProvider(widget.sessionId));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final SessionDetailScreen(:sessionId, :initial, :heroTag) = widget;
    // Re-checks ongoing / past-deadline states every minute.
    ref.watch(minuteTickProvider);
    final async = ref.watch(sessionProvider(sessionId));
    final session = async.value ?? (async.hasError ? null : initial);

    if (session != null && session.isHost) {
      return HostSessionView(
        session: session,
        onOptions: _optionsFor(context, ref, session),
      );
    }

    final Widget body;
    Widget? bottomBar;
    if (session != null) {
      body = _SessionDetailBody(session: session, heroTag: heroTag);
      bottomBar = _SessionActionBar(session: session);
    } else if (async.hasError) {
      body = const SingleChildScrollView(
        child: TikumEmptyState(
          icon: TikumIcons.alert,
          title: "Couldn't load this session",
        ),
      );
    } else {
      body = Center(
        child: CircularProgressIndicator(color: context.colors.accent),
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
  // A friends-only session lists on the host's profile for everyone, but
  // only friends (or the invited, above) can join (sessions.md).
  if (joinable) return _View.canJoin;
  return _View.closed;
}

/// Closed to me only because it's friends-only and I'm not the host's
/// friend.
bool _friendsOnlyToMe(Session s) =>
    s.canJoin && s.isFriendOnly && !s.host.isFriend;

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
  } else if ((v == _View.joined || v == _View.host) && s.isConfirmed) {
    // Only the status: past its deadline an under-minimum session without
    // auto-cancel stays `open` for the host to decide (jobs.md).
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
  TikumColors.violet,
];

Color _avatarColor(String userId) {
  var hash = 0;
  for (final unit in userId.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return _avatarPalette[hash % _avatarPalette.length];
}

// ---------------------------------------------------------------- actions

void _toast(BuildContext context, String message) =>
    showTikumToast(context, message);

/// Waits for the session's refetch after an action, so the page never shows
/// the state from before it. A failed refetch keeps the old data.
Future<void> _settled(WidgetRef ref, String sessionId) async {
  try {
    await ref.read(sessionProvider(sessionId).future);
  } catch (_) {
    // The page shows its error or the old data.
  }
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
      // Busy until the page has the new state, so it never shows the old
      // Leave bar after the dialog closes.
      await _settled(ref, widget.session.id);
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
      onConfirm: _submit,
      confirmBusy: _saving,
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
        label: 'Share link',
        onTap: then(() => shareSessionInvite(context, s)),
      ),
      TikumSheetActionRow(
        icon: TikumIcons.copy,
        label: 'Copy link',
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

/// Copies the link. Android 13+ confirms the copy itself, so "Link copied"
/// shows only below API 33.
Future<void> _copyInvite(BuildContext context, Session s) async {
  await Clipboard.setData(ClipboardData(text: inviteLink(s)));
  if (await systemConfirmsCopy()) return;
  if (context.mounted) _toast(context, 'Link copied');
}

void _openSession(BuildContext context, String id) =>
    context.push('/session/$id');

// ---------------------------------------------------------------- body

class _SessionDetailBody extends ConsumerWidget {
  const _SessionDetailBody({required this.session, this.heroTag});

  final Session session;

  /// The cover's [Hero] tag ([SessionDetailScreen.heroTag]).
  final String? heroTag;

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

    final middle = <Widget>[
      TikumFeeSummary(
        label: feeSummaryLabel(s),
        amount: feeSummaryAmount(s),
        detail: feeSummaryDetail(s),
      ),
      if (!hideDetails) ...[_participants(context, s, me?.id), _about(s)],
    ];

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          // The notice slots stay in the tree (keyed), so a notice grows in
          // and folds away and the ticket moves smoothly.
          Column(
            key: const ValueKey('top-notices'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _NoticeSlot(
                switchKey: v,
                padding: const EdgeInsets.only(bottom: 14),
                children: _topNotices(context, s, v, replacement),
              ),
              _ticket(context, s, v),
            ],
          ),
          ...middle.take(middle.length - 1),
          Column(
            key: const ValueKey('bottom-notices'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              middle.last,
              _NoticeSlot(
                switchKey: v,
                padding: const EdgeInsets.only(top: 14),
                children: _bottomNotices(
                  s,
                  v,
                  me?.attendedCount,
                  me?.attendanceRecordedCount,
                ),
              ),
            ],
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
      _View.closed when _friendsOnlyToMe(s) => neutral(
        TikumIcons.lock,
        'Friends only',
        "Only $host's friends can join.",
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
      heroTag: heroTag,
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

// ---------------------------------------------------------------- notices

/// The top or bottom notices. A new notice grows in (medium, enter) while it
/// fades in (150 ms); a notice that goes folds away while it fades out, so
/// what sits below moves smoothly. [padding] is the gap to the neighbour,
/// only while there is a notice.
class _NoticeSlot extends StatelessWidget {
  const _NoticeSlot({
    required this.switchKey,
    required this.padding,
    required this.children,
  });

  /// A change crossfades the notices.
  final Object switchKey;
  final EdgeInsets padding;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final Widget child = children.isEmpty
        ? const SizedBox(key: ValueKey('no-notice'), width: double.infinity)
        : Padding(
            key: ValueKey(switchKey),
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: children,
            ),
          );
    return TikumAnimatedSize(
      duration: TikumMotion.of(context, TikumMotion.medium),
      curve: TikumMotion.enter,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: TikumMotion.fadeOf(context, TikumMotion.short),
        // Sized by the incoming notice only, so the size animation starts
        // right away; the leaving one fades out under the clip.
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topCenter,
          children: [
            for (final p in previous)
              Positioned(top: 0, left: 0, right: 0, child: p),
            ?current,
          ],
        ),
        child: child,
      ),
    );
  }
}

// ---------------------------------------------------------------- action bar

/// The bottom bar. An action keeps its button busy until the session's
/// refetch arrives, then the bar for the new state fades through (out
/// 100 ms, in 200 ms).
class _SessionActionBar extends ConsumerStatefulWidget {
  const _SessionActionBar({required this.session});

  final Session session;

  @override
  ConsumerState<_SessionActionBar> createState() => _SessionActionBarState();
}

class _SessionActionBarState extends ConsumerState<_SessionActionBar> {
  static const _fadeIn = Duration(milliseconds: 200);
  static const _fadeOut = Duration(milliseconds: 100);

  /// The running action's button, and the view it was tapped in.
  ({_View view, bool primary})? _busy;

  /// Runs [action], waits for the refetch, then toasts [message] (or the API
  /// error). [haptic]: a light tap once the user has joined.
  Future<void> _act(
    bool primary,
    Future<Session> Function() action,
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
    bool haptic = false,
  }) => runOnce(() async {
    final s = widget.session;
    setState(() => _busy = (view: _viewOf(s), primary: primary));
    try {
      final result = await action();
      await _settled(ref, s.id);
      if (!mounted) return;
      if (haptic && result.isJoined) HapticFeedback.lightImpact();
      showTikumToast(
        context,
        message,
        actionLabel: actionLabel,
        onAction: onAction,
      );
    } on TikumApiException catch (e) {
      await _settled(ref, s.id);
      if (!mounted) return;
      showTikumToast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  });

  /// Join and Request to join confirm in [_JoinConfirmDialog] first. The
  /// page joins once it closes, so the outcome toasts on the page.
  Future<void> _join(SessionActions actions, Session s) async {
    final confirmed = await showTikumDialog<bool>(
      context,
      builder: (_) => _JoinConfirmDialog(session: s),
    );
    if (confirmed != true || !mounted) return;
    await _act(
      true,
      () => actions.join(s.id),
      s.isRequestPrivacy ? 'Request sent' : 'You joined ${s.name}',
      haptic: true,
    );
  }

  void _cancelRequest(SessionActions actions, Session s) {
    _act(true, () => actions.leave(s.id), 'Request cancelled');
  }

  void _accept(SessionActions actions, Session s) {
    final invitation = s.myInvitation;
    if (invitation == null) return;
    _act(
      true,
      () => actions.respondToInvitation(invitation.id, 'accepted', s.id),
      'You joined ${s.name}',
      haptic: true,
    );
  }

  void _decline(SessionActions actions, Session s) {
    final invitation = s.myInvitation;
    if (invitation == null) return;
    _act(
      false,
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

  @override
  Widget build(BuildContext context) {
    final view = _viewOf(widget.session);
    final busy = _busy?.view == view ? _busy : null;
    final key = ValueKey(view);
    return AnimatedSwitcher(
      duration: TikumMotion.fadeOf(context, _fadeIn),
      reverseDuration: TikumMotion.fadeOf(context, _fadeOut),
      switchInCurve: TikumMotion.enter,
      switchOutCurve: TikumMotion.exit,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.bottomCenter,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, animation) {
        // The leaving bar takes no taps.
        final leaving = child.key != key;
        return FadeTransition(
          opacity: animation,
          child: IgnorePointer(
            ignoring: leaving,
            child: ExcludeSemantics(excluding: leaving, child: child),
          ),
        );
      },
      child: KeyedSubtree(
        key: key,
        child: _bar(
          context,
          view,
          primaryBusy: busy?.primary == true,
          secondaryBusy: busy?.primary == false,
        ),
      ),
    );
  }

  Widget _bar(
    BuildContext context,
    _View view, {
    required bool primaryBusy,
    required bool secondaryBusy,
  }) {
    final s = widget.session;
    final actions = ref.read(sessionActionsProvider);
    void chat() => openSessionChat(context, ref, s.id);
    void contactHost() => openDirectChat(context, ref, s.host.id);

    switch (view) {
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
          onPrimary: s.canLeave ? () => _cancelRequest(actions, s) : null,
          primaryBusy: primaryBusy,
        );
      case _View.invited:
        return TikumActionBar(
          secondaryLabel: 'Decline',
          onSecondary: () => _decline(actions, s),
          primaryLabel: 'Accept & join',
          onPrimary: () => _accept(actions, s),
          primaryBusy: primaryBusy,
          secondaryBusy: secondaryBusy,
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
          onPrimary: () => _join(actions, s),
          primaryBusy: primaryBusy,
        );
      case _View.closed:
        return TikumActionBar(
          primaryLabel: _friendsOnlyToMe(s)
              ? 'Friends only'
              : 'Joining is closed',
          onPrimary: null,
        );
    }
  }
}

// ---------------------------------------------------------------- join

/// Join confirmation popup (app-structure.md § Session page, Join): what the
/// user joins and what it costs, before POST /sessions/{id}/join. Pops true
/// to join; Cancel joins nothing. An invitation's Accept & join skips it.
class _JoinConfirmDialog extends ConsumerWidget {
  const _JoinConfirmDialog({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The live session, so a change while the popup is open shows here.
    final s = ref.watch(sessionProvider(session.id)).value ?? session;
    final request = s.isRequestPrivacy;
    // Split total: the share once the user is one more participant.
    final joinShare = s.isSplitTotal
        ? currentSplitShare(s, joinedCount: s.joinedCount + 1)
        : null;
    return TikumDialog(
      title: request ? 'Request to join ${s.name}?' : 'Join ${s.name}?',
      body: request
          ? '${s.host.firstName} reviews your profile and attendance '
                'before the deadline.'
          : null,
      confirmLabel: request ? 'Send request' : 'Join session',
      confirmVariant: TikumButtonVariant.primary,
      onConfirm: s.canJoin ? () => Navigator.of(context).pop(true) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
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
        ],
      ),
    );
  }
}
