import 'package:add_2_calendar/add_2_calendar.dart' as cal;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart' show apiErrorCopy;
import '../../core/copy_feedback.dart';
import '../../core/format.dart';
import '../../core/haptics.dart';
import '../../core/models/models.dart' show JoinError, Session;
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/menu.dart';
import '../../core/widgets/skeleton.dart';
import '../../core/widgets/ticket.dart';
import '../chats/chat_navigation.dart';
import '../users/report_sheet.dart';
import '../users/user_widgets.dart' show TappableRow, openUserProfile;
import 'host_session_view.dart';
import 'location_screens.dart' show sessionLocationRow;

/// What `openSession` and Create pass to `/session/:id`: the session as the
/// list showed it or the API answered it, so the details draw at once, and
/// from a list the ticket's [Hero] tag prefix.
class SessionRouteExtra {
  const SessionRouteExtra({required this.session, this.heroTag});

  final Session session;
  final String? heroTag;
}

/// Session details, participant view (Figma 9a-9ab). A host sees
/// [HostSessionView] instead.
///
/// [initial] (the list's copy of the session, or Create's) is shown until
/// the session loads, so each [Hero] with prefix [heroTag] has somewhere to
/// land. A link opens without it and shows the skeleton.
class SessionDetailScreen extends ConsumerStatefulWidget {
  const SessionDetailScreen({
    super.key,
    required this.sessionId,
    this.initial,
    this.heroTag,
  });

  /// The details for `/session/:id`; [extra] is the route's extra (a
  /// [SessionRouteExtra] from `openSession` or Create, or null from a link).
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
    final provider = sessionProvider(sessionId);
    final async = ref.watch(provider);
    final failed = async.hasError && !async.retrying;
    final session = async.value ?? (failed ? null : initial);

    if (session != null && session.isHost) {
      return HostSessionView(
        heroTag: heroTag,
        session: session,
        onOptions: _optionsFor(context, ref, session),
      );
    }

    final Widget? body;
    Widget? bottomBar;
    if (session != null) {
      body = _SessionDetailBody(session: session, heroTag: heroTag);
      bottomBar = _SessionActionBar(session: session);
    } else if (failed) {
      body = TikumLoadError(
        title: "Couldn't load this session",
        retrying: async.isLoading,
        onRetry: () => ref.invalidate(provider),
      );
    } else {
      body = null;
    }

    return Scaffold(
      appBar: TikumPageHeader(
        title: 'Session',
        actionMenu: session == null ? null : _optionsFor(context, ref, session),
      ),
      body: TikumHandoff(
        solid: session != null,
        skeleton: const TikumSessionSkeleton(),
        child: body,
      ),
      bottomNavigationBar: bottomBar,
    );
  }
}

// ---------------------------------------------------------------- state

/// The user's part in the session. It picks the first tag and the action bar.
enum _Part { member, requested, invited, canJoin, none }

_Part _partOf(Session s) {
  if (s.isJoined) return _Part.member;
  // Requests and invitations end at the deadline. It may pass while the page
  // is open.
  if (s.isPastDeadline) return _Part.none;
  if (s.isPending) return _Part.requested;
  if (s.isInvited) return _Part.invited;
  return s.canJoin ? _Part.canJoin : _Part.none;
}

/// The user's part in the session, then where the session stands. Requested
/// stands alone: it already says that the session takes requests.
List<(String, TikumTagStyle)> _tags(Session s) => [
  ?switch (_partOf(s)) {
    _Part.member => ('JOINED', TikumTagStyle.strong),
    _Part.requested => ('REQUESTED', TikumTagStyle.strong),
    _Part.invited => ('INVITED', TikumTagStyle.strong),
    _Part.none when s.hasExpiredInvitation => ('EXPIRED', TikumTagStyle.alert),
    _ => null,
  },
  if (_partOf(s) != _Part.requested) ?sessionStatusTag(s),
];

/// The one notice above the ticket: the session won't take place, or the user
/// can't join it. The reason is the sentence a refused join gives.
TikumNotice? _notice(BuildContext context, Session s) {
  if (s.isInactive) return inactiveNotice(context, s);
  if (_partOf(s) != _Part.none) return null;
  final error = s.isPastDeadline ? JoinError.deadlinePassed : s.joinError!;
  final reason = apiErrorCopy[error.code]!;
  if (s.hasExpiredInvitation) {
    return TikumNotice(title: 'Your invitation expired', body: reason);
  }
  return TikumNotice(
    tone: TikumTone.neutral,
    icon: TikumIcons.lock,
    title: reason,
  );
}

String _venueDetail(Session s) {
  final km = s.distanceKm;
  if (km == null) return s.area.nameWithCity;
  return '${s.area.nameWithCity} · ${distanceLabel(km)}';
}

/// Caption beside the participant avatars: "You, Raka and 6 others". Names
/// two people at most: the user, then their friends, then the host.
String _participantsCaption(Session s) {
  final known = {
    for (final p in s.friendsGoing) p.id: p.firstName,
    s.host.id: s.host.firstName,
  };
  final names = [if (s.isJoined) 'You', ...known.values].take(2).toList();
  final others = s.joinedCount - names.length;
  if (others <= 0) return names.join(' and ');
  return '${names.join(', ')} and ${others == 1 ? '1 other' : '$others others'}';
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

/// Waits until the session has the state from after an action. The action's
/// answer brings it; the session loads again only when the API refused, or
/// when a load was under way. A failed load keeps the old data.
Future<void> _settled(WidgetRef ref, String sessionId) async {
  try {
    await readAnswer(ref, sessionProvider(sessionId).future);
  } catch (_) {
    // The page shows its error or the old data.
  }
}

Future<void> _confirmLeave(BuildContext context, Session s) async {
  final left = await showTikumDialog<bool>(
    context,
    builder: (_) => _LeaveSessionDialog(session: s),
  );
  if (left != true || !context.mounted) return;
  await keyboardDown(context);
  if (context.mounted) showTikumToast(context, 'You left ${s.name}');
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
        ? "Tell the host why you're leaving"
        : reason.length > 300
        ? 'Keep it to 300 characters'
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
      // Busy until the page has the new state, so it doesn't show the old
      // Leave bar after the dialog closes. Not for long: a stalled
      // connection would keep the dialog open for over a minute.
      await _settled(
        ref,
        widget.session.id,
      ).timeout(const Duration(seconds: 3), onTimeout: () {});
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
    Widget? summary;
    if (s.isSplitTotal) {
      final before = currentSplitShare(s);
      final after = currentSplitShare(s, joinedCount: s.joinedCount - 1);
      if (after != before) {
        summary = TikumFeeSummary(
          label: 'The others will pay more',
          amount:
              '${formatRupiahShort(before)} → ${formatRupiahShort(after)} / person',
        );
      }
    }

    final dialog = TikumDialog(
      title: 'Leave ${s.name}?',
      body: s.isPastDeadline
          ? 'If you leave now, it counts as an absence'
          : s.isRequestPrivacy
          ? "You'd need to request again to rejoin"
          : "You can join again before the deadline if there's space",
      cancelLabel: 'Stay',
      onCancel: () => Navigator.of(context).maybePop(),
      confirmLabel: 'Leave',
      onConfirm: _submit,
      confirmBusy: _saving,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: TikumSpace.lg,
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
    return PopScope(canPop: !_saving, child: dialog);
  }
}

/// The host can cancel until the start, not once cancelled or rescheduled
/// (sessions.md § POST /sessions/{id}/cancel).
bool hostCanCancel(Session s) =>
    s.isHost && !s.isDraft && !s.isInactive && !s.isOngoing && !s.isEnded;

/// The rows of the ⋯ menu (app-structure.md § Session details, Options).
List<TikumMenuAction> _optionItems(
  BuildContext context,
  WidgetRef ref,
  Session s,
) => [
  if ((s.isHost || s.isJoined) && !s.isInactive && !s.isEnded)
    TikumMenuItem(
      icon: TikumIcons.calendar,
      label: 'Add to calendar',
      value: () => _addToCalendar(context, s),
    ),
  if (!s.isFriendOnly) ...[
    TikumMenuItem(
      icon: TikumIcons.share,
      label: 'Share link',
      value: () => shareSessionInvite(context, s),
    ),
    TikumMenuItem(
      icon: TikumIcons.copy,
      label: 'Copy link',
      value: () => _copyInvite(context, s),
    ),
  ],
  if (hostCanCancel(s))
    TikumMenuItem(
      icon: TikumIcons.x,
      label: 'Cancel session',
      alert: true,
      value: () => showCancelSessionDialog(context, s),
    ),
  if (!s.isHost)
    TikumMenuItem(
      icon: TikumIcons.flag,
      label: 'Report session',
      alert: true,
      value: () => showReportSheet(
        context,
        ref,
        target: ReportTarget.session(sessionId: s.id, name: s.host.firstName),
      ),
    ),
];

/// The ⋯ menu; null (no ⋯) when it would be empty.
List<TikumMenuAction> Function()? _optionsFor(
  BuildContext context,
  WidgetRef ref,
  Session s,
) => _optionItems(context, ref, s).isEmpty
    ? null
    : () => _optionItems(context, ref, s);

Future<void> _addToCalendar(BuildContext context, Session s) async {
  final event = cal.Event(
    title: s.name,
    description: s.isFriendOnly
        ? 'Tikum session hosted by ${s.host.firstName}'
        : 'Tikum session hosted by ${s.host.firstName}\n${inviteLink(s)}',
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

// ---------------------------------------------------------------- body

class _SessionDetailBody extends ConsumerWidget {
  const _SessionDetailBody({required this.session, this.heroTag});

  final Session session;

  /// The ticket's [Hero] tag prefix ([SessionDetailScreen.heroTag]).
  final String? heroTag;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = session;
    final hasBar = _partOf(s) != _Part.none;
    final me = ref.watch(meProvider).value;

    return SingleChildScrollView(
      padding: hasBar ? TikumInsets.pageAboveBar : TikumInsets.page,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _NoticeSlot(padding: noticePadding(s), notice: _notice(context, s)),
          ?earlierSessionLink(context, s),
          _ticket(context, s),
          const SizedBox(height: TikumSpace.lg),
          TikumFeeSummary(
            heroTag: heroTag,
            label: feeSummaryLabel(s),
            amount: feeSummaryAmount(s),
          ),
          _participants(context, s, me?.id),
          SessionAbout(s),
          const SizedBox(height: TikumSpace.lg),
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

  Widget _ticket(BuildContext context, Session s) {
    return TikumSessionTicket(
      categoryName: s.categoryLabel,
      categoryColor: TikumColors.category(s.category.slug),
      whenLabel: ticketWhenLabel(s.startTime),
      title: s.name,
      imagePath: s.coverImage,
      tags: _tags(s),
      infoRows: [
        TikumInfoRow(
          icon: TikumIcons.calendar,
          title: sessionRangeLabel(s),
          detail: deadlineLine(s),
        ),
        sessionLocationRow(s, heroTag: heroTag, areaLine: _venueDetail(s)),
        TikumInfoRow(
          icon: TikumIcons.user,
          title: hostedByLabel(s),
          detail: hostStatsLabel(s),
          onTap: () => openUserProfile(context, s.host.id),
        ),
      ],
      filled: s.takenCount,
      max: s.maxParticipants,
      slotCaption: slotFacts(s),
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
      label: "See who's going",
      child: TappableRow(
        onTap: () => context.push('/session/${s.id}/participants'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TikumSectionTitle(
              "Who's going",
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
                          p.photoUrl,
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
}

// ---------------------------------------------------------------- notices

/// The notice above the ticket. It stays in the tree, so a new notice grows in
/// (medium, enter) while it fades in (150 ms), one that goes folds away while
/// it fades out, and what sits below moves smoothly. [padding] is the gap to
/// the neighbour, only while there is a notice.
class _NoticeSlot extends StatelessWidget {
  const _NoticeSlot({required this.padding, required this.notice});

  final EdgeInsets padding;

  /// A change of its title crossfades the notices.
  final TikumNotice? notice;

  @override
  Widget build(BuildContext context) {
    final notice = this.notice;
    final Widget child = notice == null
        ? const SizedBox(key: ValueKey('no-notice'), width: double.infinity)
        : Padding(key: ValueKey(notice.title), padding: padding, child: notice);
    return TikumAnimatedSize(
      duration: TikumMotion.of(context, TikumMotion.medium),
      curve: TikumMotion.enter,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: TikumMotion.fadeOf(context, TikumMotion.short),
        reverseDuration: TikumMotion.exitOf(context, TikumMotion.short),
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

/// The bottom bar. An action keeps its button busy until its answer
/// arrives, then the bar for the new state crossfades in. Join and
/// Accept & join show their check instead, and then the same bar morphs into
/// the joined one: the button becomes Chat and Leave grows in beside it.
class _SessionActionBar extends ConsumerStatefulWidget {
  const _SessionActionBar({required this.session});

  final Session session;

  @override
  ConsumerState<_SessionActionBar> createState() => _SessionActionBarState();
}

class _SessionActionBarState extends ConsumerState<_SessionActionBar> {
  /// The running action's button, and the user's part when it was tapped.
  ({_Part part, bool primary})? _busy;

  /// The session as it was when Join or Accept & join was tapped: the bar
  /// draws it until the check has shown, while the page above already has
  /// the new state.
  Session? _held;

  /// The held bar's primary button shows its check.
  bool _done = false;

  /// A new number puts a new bar in, crossfading; a bar that morphs into the
  /// next one keeps it.
  int _barGeneration = 0;
  _Part? _barPart;

  /// Join or Accept & join, then the joined bar: the same bar, morphing.
  static bool _morphs(_Part from, _Part to) =>
      to == _Part.member && (from == _Part.canJoin || from == _Part.invited);

  /// Runs [action], waits for the new state, then toasts [message] (or the
  /// API error). [haptic]: a light tap once the user has joined. [hold]: the bar
  /// keeps the tapped state and shows the primary button's check for
  /// [TikumMotion.doneHold] before it moves on.
  Future<void> _act(
    bool primary,
    Future<Session> Function() action,
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
    bool haptic = false,
    bool hold = false,
  }) => runOnce(() async {
    final s = widget.session;
    setState(() {
      _busy = (part: _partOf(s), primary: primary);
      if (hold) _held = s;
    });
    try {
      final result = await action();
      await _settled(ref, s.id);
      if (!mounted) return;
      if (haptic && result.isJoined) TikumHaptics.success();
      showTikumToast(
        context,
        message,
        actionLabel: actionLabel,
        onAction: onAction,
      );
      if (hold) {
        setState(() {
          _busy = null;
          _done = true;
        });
        await Future<void>.delayed(TikumMotion.doneHold);
      }
    } on TikumApiException catch (e) {
      // The bar lets go of the tapped state now, so it shows the refetch.
      if (mounted) setState(() => _held = null);
      await _settled(ref, s.id);
      if (!mounted) return;
      showTikumToast(context, e.message);
    } finally {
      if (mounted) {
        setState(() {
          _busy = null;
          _held = null;
          _done = false;
        });
      }
    }
  }, key: ('session', widget.session.id));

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
      hold: true,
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
      hold: true,
    );
  }

  void _decline(SessionActions actions, Session s) {
    final invitation = s.myInvitation;
    if (invitation == null) return;
    // The toast can outlive this page, so a refused Undo answers above it.
    final app = Navigator.of(context, rootNavigator: true).context;
    _act(
      false,
      () => actions.respondToInvitation(invitation.id, 'declined', s.id),
      'Invitation declined',
      actionLabel: 'Undo',
      onAction: () async {
        // Undo re-opens the invitation.
        try {
          await actions.respondToInvitation(invitation.id, 'pending', s.id);
        } on TikumApiException catch (e) {
          if (app.mounted) showTikumToast(app, e.message);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _held ?? widget.session;
    final part = _partOf(s);
    final shown = _barPart;
    if (shown != null && shown != part && !_morphs(shown, part)) {
      _barGeneration++;
    }
    _barPart = part;
    final busy = _busy?.part == part ? _busy : null;
    final key = ValueKey(_barGeneration);
    return AnimatedSwitcher(
      duration: TikumMotion.fadeOf(context, TikumMotion.crossFade),
      reverseDuration: TikumMotion.exitOf(context, TikumMotion.crossFade),
      switchInCurve: TikumMotion.fade,
      switchOutCurve: TikumMotion.fadeAway,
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
          s,
          part,
          primaryBusy: busy?.primary == true,
          secondaryBusy: busy?.primary == false,
          primaryDone: _done,
        ),
      ),
    );
  }

  Widget _bar(
    BuildContext context,
    Session s,
    _Part part, {
    required bool primaryBusy,
    required bool secondaryBusy,
    required bool primaryDone,
  }) {
    final actions = ref.read(sessionActionsProvider);

    switch (part) {
      // The session chat is for members (UC-08 alternate flow 2a), in every
      // state of the session.
      case _Part.member:
        return TikumActionBar(
          secondaryLabel: s.canLeave ? 'Leave' : null,
          secondaryTone: TikumTone.alert,
          secondarySemanticLabel: 'Leave session',
          secondaryFlex: 5,
          primaryFlex: 8,
          onSecondary: () => _confirmLeave(context, s),
          primaryLabel: 'Chat',
          onPrimary: () => openSessionChat(context, ref, s),
        );
      case _Part.requested:
        return TikumActionBar(
          primaryLabel: 'Cancel request',
          primaryVariant: TikumButtonVariant.secondaryDestructive,
          onPrimary: () => _cancelRequest(actions, s),
          primaryBusy: primaryBusy,
        );
      case _Part.invited:
        return TikumActionBar(
          secondaryLabel: 'Decline',
          secondaryTone: TikumTone.alert,
          onSecondary: () => _decline(actions, s),
          primaryLabel: 'Accept & join',
          onPrimary: () => _accept(actions, s),
          primaryBusy: primaryBusy,
          secondaryBusy: secondaryBusy,
          primaryDone: primaryDone,
        );
      case _Part.canJoin:
        return TikumActionBar(
          primaryLabel: s.isRequestPrivacy ? 'Request to join' : 'Join',
          onPrimary: () => _join(actions, s),
          primaryBusy: primaryBusy,
          primaryDone: primaryDone,
        );
      // Nothing to do here: the notice says why.
      case _Part.none:
        return const SizedBox.shrink();
    }
  }
}

// ---------------------------------------------------------------- join

/// Join confirmation popup (app-structure.md § Session page, Join): only the
/// question, since the page behind it shows the details, before
/// POST /sessions/{id}/join. Pops true to join; Cancel joins nothing. An
/// invitation's Accept & join skips it.
class _JoinConfirmDialog extends ConsumerWidget {
  const _JoinConfirmDialog({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The live session, so a change while the popup is open shows here.
    final s = ref.watch(sessionProvider(session.id)).value ?? session;
    final request = s.isRequestPrivacy;
    // Split total above its minimum: one more participant lowers the share
    // the page shows (BB-02-13, D1 = A).
    final joinShare = s.isSplitTotal
        ? currentSplitShare(s, joinedCount: s.joinedCount + 1)
        : null;
    return TikumDialog(
      title: request ? 'Request to join ${s.name}?' : 'Join ${s.name}?',
      body: joinShare != null && joinShare < currentSplitShare(s)
          ? 'Your share drops to ${formatRupiahShort(joinShare)}'
          : null,
      confirmLabel: request ? 'Send request' : 'Join session',
      confirmVariant: TikumButtonVariant.primary,
      onConfirm: s.canJoin ? () => Navigator.of(context).pop(true) : null,
    );
  }
}
