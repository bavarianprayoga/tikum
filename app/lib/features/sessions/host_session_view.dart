import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart' show ShareParams, SharePlus;

import '../../core/clock.dart' show tikumNow;
import '../../core/format.dart';
import '../../core/models/models.dart' show Session, movedLabel;
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/host_widgets.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/menu.dart';
import '../../core/widgets/rows.dart';
import '../../core/widgets/ticket.dart';
import '../chats/chat_navigation.dart';
import 'host_pickers.dart';
import 'location_screens.dart' show sessionLocationRow;

/// Wraps the ticket while it rises in after publishing.
const _printKey = ValueKey('host-ticket-print');

/// Opens the share sheet with the session's invite link: the options sheet's
/// "Share link" and the toast after publishing. Friend-only sessions have no
/// link.
Future<void> shareSessionInvite(BuildContext context, Session s) async {
  final text =
      '${s.name} at ${s.placeName}, ${dayTimeLabel(s.startTime)}\n'
      '${inviteLink(s)}';
  try {
    await SharePlus.instance.share(ShareParams(text: text));
  } catch (_) {
    if (context.mounted) {
      showTikumToast(context, "Couldn't share the session. Try again.");
    }
  }
}

/// "Your session": the host's view of a session (Figma 9i upcoming, 9e
/// under minimum after the deadline, 9u ongoing, 9w ended). Shown by
/// SessionDetailScreen when the current user hosts the session.
///
/// Opened from Create as `/session/<id>?created=1`, the ticket prints out
/// once and a toast offers the next step: Share, or Invite friends for a
/// friend-only session. Other visits (no flag) show it as it is.
class HostSessionView extends ConsumerStatefulWidget {
  final String? heroTag;
  const HostSessionView({
    this.heroTag,
    super.key,
    required this.session,
    this.onOptions,
  });

  final Session session;

  /// The `more` button (options sheet).
  final List<TikumMenuAction> Function()? onOptions;

  @override
  ConsumerState<HostSessionView> createState() => _HostSessionViewState();
}

class _HostSessionViewState extends ConsumerState<HostSessionView> {
  /// The route carries `?created=1`. Read once, when this view first shows,
  /// so rebuilds and coming back to the page never replay it.
  bool? _created;

  /// The page's entrance, while the toast waits for its end.
  Animation<double>? _entrance;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_created != null) return;
    final created =
        GoRouter.maybeOf(context) != null &&
        GoRouterState.of(context).uri.queryParameters['created'] == '1';
    _created = created;
    if (created) WidgetsBinding.instance.addPostFrameCallback(_waitToToast);
  }

  /// Create is still on screen until this page has arrived: a toast before
  /// that shows on both pages and goes with the old one. Asked after the
  /// first frame: in it Flutter may lay the page out offstage to measure its
  /// heroes, and the entrance then reads as over. That is so when the session
  /// is there at once, as it is from Create.
  void _waitToToast(Duration _) {
    if (!mounted) return;
    final entrance = ModalRoute.of(context)?.animation;
    if (entrance == null || entrance.isCompleted) return _showCreatedToast();
    _entrance = entrance..addStatusListener(_onEntrance);
  }

  void _onEntrance(AnimationStatus status) {
    if (!status.isCompleted) return;
    _entrance?.removeStatusListener(_onEntrance);
    _entrance = null;
    _toastNextFrame();
  }

  void _toastNextFrame() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _showCreatedToast();
  });

  @override
  void dispose() {
    _entrance?.removeStatusListener(_onEntrance);
    super.dispose();
  }

  void _showCreatedToast() {
    final friendOnly = widget.session.isFriendOnly;
    showTikumToast(
      context,
      'Session created',
      // Friend-only sessions have no link to share.
      actionLabel: friendOnly ? 'Invite friends' : 'Share',
      onAction: () {
        if (!mounted) return;
        final s = widget.session;
        if (friendOnly) {
          unawaited(context.push('/session/${s.id}/invite'));
        } else {
          unawaited(shareSessionInvite(context, s));
        }
      },
    );
  }

  /// After publishing, [ticket] feeds out from under the header once, like a
  /// printed ticket: its bottom edge leads, and what's under it on the page
  /// slides down with the paper. Reduced motion: a short fade.
  Widget _print(Widget ticket) {
    if (_created != true) return ticket;
    if (TikumMotion.reduced(context)) {
      return TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: TikumMotion.fadeOf(context, TikumMotion.printOut),
        builder: (context, t, child) =>
            Opacity(key: _printKey, opacity: t, child: child),
        child: ticket,
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: TikumMotion.printOut,
      // The page arrives first, then the paper starts, quick and even.
      curve: const Interval(0.16, 1, curve: Cubic(0.3, 0.1, 0.15, 1)),
      builder: (context, t, child) => CustomPaint(
        foregroundPainter: _SlotPainter(
          // Gone once the ticket is out.
          opacity: ((1 - t) / 0.15).clamp(0.0, 1.0),
          edge: context.colors.borderStrong,
        ),
        child: ClipRect(
          child: Align(
            key: _printKey,
            alignment: Alignment.bottomCenter,
            heightFactor: t,
            child: child,
          ),
        ),
      ),
      child: ticket,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final onOptions = widget.onOptions;
    final participants = ref.watch(participantsProvider(s.id)).value;
    final requests = participants?.requests.length ?? 0;

    return Scaffold(
      appBar: TikumPageHeader(title: 'Your session', actionMenu: onOptions),
      body: SingleChildScrollView(
        padding: TikumInsets.pageAboveBar,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: TikumSpace.lg,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final notice in _notices(context, s))
                  Padding(padding: noticePadding(s), child: notice),
                ?earlierSessionLink(context, s),
                _print(_ticket(s)),
              ],
            ),
            TikumFeeSummary(
              heroTag: widget.heroTag,
              label: feeSummaryLabel(s),
              amount: feeSummaryAmount(s),
              detail: feeSummaryDetail(s),
            ),
            _navCard(context, ref, s, requests),
          ],
        ),
      ),
      bottomNavigationBar: _actionBar(context, ref, s),
    );
  }

  List<Widget> _notices(BuildContext context, Session s) {
    if (s.isCancelled) {
      final reason = cancelReasonLabel(s);
      return [
        TikumNotice(
          title: 'This session was cancelled',
          body: reason == null ? null : reasonLine(reason),
        ),
      ];
    }
    if (s.isRescheduled) return [movedNotice(context, s)];
    if (isUnderMinimum(s)) {
      return [
        TikumNotice(
          title: '${s.takenCount} joined, ${s.minParticipants} needed',
          body:
              'Choose before ${dayTimeLabel(s.startTime)}, or Tikum cancels '
              'it',
          secondaryLabel: 'Cancel session',
          secondaryTone: TikumTone.alert,
          onSecondary: () => showCancelSessionDialog(context, s),
          primaryLabel: 'Reschedule',
          onPrimary: () => showRescheduleSheet(context, s),
        ),
      ];
    }
    return const [];
  }

  Widget _ticket(Session s) {
    return TikumSessionTicket(
      heroTag: widget.heroTag,
      categoryName: s.categoryLabel,
      categoryColor: TikumColors.category(s.category.slug),
      whenLabel: ticketWhenLabel(s.startTime),
      title: s.name,
      imagePath: s.coverImage,
      tags: [
        if (!s.isInactive) ('HOST', TikumTagStyle.strong),
        ?sessionStatusTag(s),
      ],
      infoRows: [
        TikumInfoRow(
          icon: TikumIcons.calendar,
          title: sessionRangeLabel(s),
          detail: _whenDetail(s),
        ),
        sessionLocationRow(
          s,
          heroTag: widget.heroTag,
          areaLine: s.area.nameWithCity,
        ),
      ],
      filled: s.takenCount,
      max: s.maxParticipants,
      slotCaption: slotFacts(s),
    );
  }

  Widget _navCard(
    BuildContext context,
    WidgetRef ref,
    Session s,
    int requests,
  ) {
    // This page keeps the participants alive (the requests count), so they
    // load again each time the list is opened.
    void open(String page) {
      ref.invalidate(participantsProvider(s.id));
      context.push('/session/${s.id}/$page');
    }

    // An open session at its start is about to be auto-cancelled, so only
    // a confirmed or finished one has attendance (as the API's
    // `Session.attendanceWindowOpen`).
    if (s.isAttendanceOpen) {
      return TikumNavCard(
        icon: TikumIcons.check,
        title: 'Mark attendance',
        detail: '${s.joinedCount} joined',
        onTap: () => open('attendance'),
      );
    }
    // Waiting requests matter only before the start.
    final showRequests = requests > 0 && s.isUpcoming;
    final parts = [
      '${s.takenCount} joined',
      if (s.reservedSlots > 0) 'incl. ${s.reservedSlots} reserved',
      if (showRequests)
        requests == 1 ? '1 request waiting' : '$requests requests waiting',
    ];
    return TikumNavCard(
      icon: TikumIcons.users,
      title: "Manage who's going",
      detail: parts.take(2).join(' · '),
      extraDetail: parts.length == 3 ? parts.last : null,
      badgeCount: showRequests ? requests : null,
      onTap: () => open('participants'),
    );
  }

  Widget _actionBar(BuildContext context, WidgetRef ref, Session s) {
    void chat() => openSessionChat(context, ref, s);

    if (s.isInactive) {
      return TikumActionBar(primaryLabel: 'View chat', onPrimary: chat);
    }
    if (s.isEnded) {
      return TikumActionBar(
        secondaryLabel: 'Chat',
        onSecondary: chat,
        primaryLabel: 'Host again',
        onPrimary: () => context.push('/create/new?hostAgain=${s.id}'),
      );
    }
    if (s.isOngoing) {
      return TikumActionBar(primaryLabel: 'Chat', onPrimary: chat);
    }
    return TikumActionBar(
      secondaryLabel: 'Edit',
      onSecondary: () => context.push('/session/${s.id}/edit'),
      primaryLabel: 'Chat',
      onPrimary: chat,
    );
  }
}

/// The banner of a session replaced by a new one, for everyone who opens it
/// (app-structure.md § Moved to a new session).
TikumNotice movedNotice(BuildContext context, Session s) => TikumNotice(
  tone: TikumTone.neutral,
  icon: TikumIcons.repeat,
  title: movedLabel,
  body: changedNote(s),
  linkLabel: 'View new session',
  onLink: () => context.push('/session/${s.rescheduledTo!.id}'),
);

/// The link above the ticket of a session that replaced an earlier one.
Widget? earlierSessionLink(BuildContext context, Session s) {
  final from = s.rescheduledFrom;
  if (from == null) return null;
  return Align(
    alignment: Alignment.centerLeft,
    child: TikumTextButton(
      label: 'Moved from an earlier session  ›',
      onPressed: () => context.push('/session/${from.id}'),
    ),
  );
}

/// The gap below the notices above the ticket. [earlierSessionLink] brings
/// its own.
EdgeInsets noticePadding(Session s) =>
    EdgeInsets.only(bottom: s.rescheduledFrom == null ? TikumSpace.lg : 0);

/// After the confirmation deadline, not started, and fewer people (joined +
/// reserved) than the minimum: the host must cancel or reschedule (9e).
/// A confirmed session stays confirmed after a late leave (jobs.md), so
/// only an `open` one past its deadline is cancelled at the start.
bool isUnderMinimum(Session s) =>
    s.status == 'open' &&
    !s.isEnded &&
    !s.isOngoing &&
    s.isPastDeadline &&
    s.takenCount < s.minParticipants;

/// The tag that says where a session stands, for the host and everyone else.
/// Green: there's a spot, and the user is in or may take it. Violet: it's
/// running. Red: it was cancelled. Null for an upcoming session nobody can
/// join anymore: full, or past its deadline.
(String, TikumTagStyle)? sessionStatusTag(Session s) {
  if (s.isCancelled) return ('CANCELLED', TikumTagStyle.alert);
  if (s.isRescheduled) return ('MOVED', TikumTagStyle.strong);
  if (s.isEnded) return ('ENDED', TikumTagStyle.outline);
  if (s.isOngoing) return ('ONGOING', TikumTagStyle.ongoing);
  // Only the status: past its deadline an under-minimum session without
  // auto-cancel stays `open` for the host to decide (jobs.md).
  if ((s.isHost || s.isJoined) && s.isConfirmed) {
    return ('CONFIRMED', TikumTagStyle.outline);
  }
  if (s.isPastDeadline || s.isFull) return null;
  return (
    switch (s.privacy) {
      'request' => 'REQUEST TO JOIN',
      'friend_only' => 'FRIENDS ONLY',
      _ => 'OPEN',
    },
    s.joinError == null ? TikumTagStyle.open : TikumTagStyle.outline,
  );
}

String _whenDetail(Session s) {
  if (s.isCancelled) return 'Cancelled';
  if (s.isRescheduled) return 'Moved';
  if (s.isEnded) return 'Ended at ${timeLabel(s.endTime)}';
  if (s.isOngoing) return 'Happening now, until ${timeLabel(s.endTime)}';
  if (s.isPastDeadline) {
    return 'Deadline was ${dayTimeLabel(s.confirmationDeadline)}';
  }
  return 'Deadline: ${dayTimeLabel(s.confirmationDeadline)}';
}

/// Participants other than the host.
int _othersCount(Session s) {
  final n = s.joinedCount - 1;
  return n < 0 ? 0 : n;
}

// ---------------------------------------------------------------- reschedule

/// Opens the reschedule sheet (10c). On success the new session replaces
/// the current one and a toast confirms the invitations. [initialStart]
/// overrides the suggested start (one week later).
Future<void> showRescheduleSheet(
  BuildContext context,
  Session session, {
  DateTime? initialStart,
}) async {
  final created = await showTikumSheet<Session>(
    context,
    builder: (_) =>
        RescheduleSheet(session: session, initialStart: initialStart),
  );
  if (created == null || !context.mounted) return;
  const message = 'New session created. We invited everyone who joined.';
  final router = GoRouter.maybeOf(context);
  if (router == null) {
    showTikumToast(context, message);
    return;
  }
  unawaited(toastAfterLeaving(Navigator.of(context), message));
  router.pushReplacement('/session/${created.id}');
}

/// Bottom sheet: new start and end, confirmation deadline, auto-cancel and
/// "Reschedule & invite N". Pops with the new [Session].
class RescheduleSheet extends ConsumerStatefulWidget {
  const RescheduleSheet({super.key, required this.session, this.initialStart});

  final Session session;
  final DateTime? initialStart;

  @override
  ConsumerState<RescheduleSheet> createState() => _RescheduleSheetState();
}

class _RescheduleSheetState extends ConsumerState<RescheduleSheet> {
  late DateTime _start;
  late DateTime _end;
  late int _deadlineHours;
  late bool _autoCancel;
  bool _saving = false;

  /// The API's refusal, shown above the button: a toast would be painted
  /// under the sheet.
  String? _error;

  @override
  void initState() {
    super.initState();
    final s = widget.session;
    final duration = s.endTime.difference(s.startTime);
    _start = widget.initialStart ?? s.startTime.add(const Duration(days: 7));
    _end = _start.add(duration);
    _deadlineHours = deadlineHoursOf(s.startTime, s.confirmationDeadline);
    _autoCancel = s.autoCancel;
  }

  bool get _startPassed => isStartTooSoon(_start);

  bool get _deadlinePassed =>
      !_start.subtract(Duration(hours: _deadlineHours)).isAfter(tikumNow());

  Future<void> _pickStart() async {
    final picked = await pickJakartaDateTime(context, _start);
    if (picked == null || !mounted) return;
    final duration = _end.difference(_start);
    setState(() {
      _start = picked;
      _end = picked.add(duration);
    });
  }

  Future<void> _pickEnd() async {
    final picked = await pickJakartaEndTime(
      context,
      start: _start,
      current: _end,
    );
    if (picked == null || !mounted) return;
    setState(() => _end = picked);
  }

  Future<void> _pickDeadline() async {
    final picked = await pickDeadlineHours(context, _deadlineHours);
    if (picked == null || !mounted) return;
    setState(() => _deadlineHours = picked);
  }

  Future<void> _submit() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final created = await ref
          .read(hostActionsProvider)
          .reschedule(
            widget.session.id,
            start: _start,
            end: _end,
            deadlineHours: _deadlineHours,
            autoCancel: _autoCancel,
          );
      if (mounted) closeSaved(context, created);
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
    final others = _othersCount(s);
    final keyboard = MediaQuery.of(context).viewInsets.bottom;
    final blocked = _startPassed || _deadlinePassed || _saving;

    final sheet = Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: Material(
        color: context.colors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(vertical: TikumSpace.sm),
              child: TikumSheetHandle(),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: TikumInsets.page.copyWith(
                  bottom: TikumInsets.bottomGutter(context),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: TikumSpace.lg,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: TikumSpace.xs,
                      children: [
                        Text(
                          'Reschedule ${s.name}',
                          style: TikumText.title18Bold,
                        ),
                        Text(
                          'This creates a new session and invites everyone who '
                          'joined',
                          style: TikumText.body13.copyWith(
                            color: context.colors.inkMuted,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 3,
                          child: HostPickerField(
                            label: 'Start time',
                            value: dayTimeLabel(_start),
                            errorText: _startPassed
                                ? startTooSoonMessage
                                : null,
                            onTap: _pickStart,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: HostPickerField(
                            label: 'End time',
                            value: timeLabel(_end),
                            onTap: _pickEnd,
                          ),
                        ),
                      ],
                    ),
                    HostPickerField(
                      label: 'Confirmation deadline',
                      value: deadlineLabel(_deadlineHours),
                      errorText: !_startPassed && _deadlinePassed
                          ? deadlinePassedMessage
                          : null,
                      onTap: _pickDeadline,
                    ),
                    TikumToggleRow(
                      label: 'Auto-cancel if too few join',
                      description:
                          'Cancel if fewer than ${s.minParticipants} people '
                          'join by the deadline',
                      value: _autoCancel,
                      onChanged: (v) => setState(() => _autoCancel = v),
                    ),
                    if (_error case final error?) TikumErrorLine(error),
                    TikumButton(
                      label: others > 0
                          ? 'Reschedule & invite $others'
                          : 'Reschedule',
                      onPressed: blocked ? null : _submit,
                      busy: _saving,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return PopScope(
      canPop: !_saving,
      child: GestureDetector(
        // Pulling a sheet down closes it without asking the PopScope.
        onVerticalDragStart: _saving ? (_) {} : null,
        child: sheet,
      ),
    );
  }
}

/// Closes the dialog or sheet of [context] with [result] once its action has
/// gone through (it can't be closed before). Under a page that opened over
/// it meanwhile (a tapped push) it goes without one.
void closeSaved<T>(BuildContext context, T result) {
  final route = ModalRoute.of(context)!;
  final navigator = Navigator.of(context);
  if (route.isCurrent) {
    navigator.pop(result);
  } else {
    navigator.removeRoute(route);
  }
}

// ---------------------------------------------------------------- cancel

/// Opens the cancel dialog (10d); toasts "Session cancelled" on success.
Future<void> showCancelSessionDialog(
  BuildContext context,
  Session session,
) async {
  final cancelled = await showTikumDialog<bool>(
    context,
    builder: (_) => CancelSessionDialog(session: session),
  );
  if (cancelled != true || !context.mounted) return;
  await keyboardDown(context);
  if (context.mounted) showTikumToast(context, 'Session cancelled');
}

/// "Cancel `<name>`?" with a required reason. Pops true when cancelled.
class CancelSessionDialog extends ConsumerStatefulWidget {
  const CancelSessionDialog({super.key, required this.session});

  final Session session;

  @override
  ConsumerState<CancelSessionDialog> createState() =>
      _CancelSessionDialogState();
}

class _CancelSessionDialogState extends ConsumerState<CancelSessionDialog> {
  static const _missingReason = 'Add a reason for everyone who joined';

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
    // The API takes up to 300 characters, as when leaving.
    final error = reason.isEmpty
        ? _missingReason
        : reason.length > 300
        ? 'Keep it to 300 characters'
        : null;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(hostActionsProvider).cancel(widget.session.id, reason);
      if (mounted) closeSaved(context, true);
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
    final others = _othersCount(s);
    final String body;
    if (others == 0) {
      body = 'No one else has joined yet. The chat closes.';
    } else {
      final who = others == 1 ? '1 person' : '$others people';
      body = "We'll tell $who, and the chat closes";
    }

    return PopScope(
      canPop: !_saving,
      child: TikumDialog(
        title: 'Cancel ${s.name}?',
        body: body,
        cancelLabel: 'Keep session',
        onCancel: () => Navigator.of(context).maybePop(),
        confirmLabel: 'Cancel session',
        onConfirm: _submit,
        confirmBusy: _saving,
        child: TikumTextField(
          label: 'Reason everyone who joined will see',
          hint: 'e.g. Not enough people could join this week',
          controller: _reason,
          errorText: _error,
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
      ),
    );
  }
}

/// The slot the ticket comes out of: a dark bar across the top edge.
class _SlotPainter extends CustomPainter {
  const _SlotPainter({required this.opacity, required this.edge});

  final double opacity;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity == 0) return;
    final slot = RRect.fromLTRBR(
      -6,
      -3,
      size.width + 6,
      2,
      const Radius.circular(3),
    );
    canvas
      ..drawRRect(
        slot.shift(const Offset(0, 1)),
        Paint()..color = edge.withValues(alpha: opacity),
      )
      ..drawRRect(
        slot,
        Paint()..color = const Color(0xFF000000).withValues(alpha: opacity),
      );
  }

  @override
  bool shouldRepaint(_SlotPainter oldDelegate) =>
      oldDelegate.opacity != opacity || oldDelegate.edge != edge;
}
