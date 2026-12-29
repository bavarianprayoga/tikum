import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/haptics.dart';
import '../../core/models/models.dart'
    show ParticipantEntry, Session, SessionParticipants;
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/rows.dart';
import '../../core/widgets/skeleton.dart';
import '../chats/chat_navigation.dart';
import '../users/user_widgets.dart'
    show avatarHeroTag, TappableRow, openUserProfile;
import 'participant_avatars.dart';

/// Participants of a session (app-structure.md § Who's going; Figma 11a, 11a
/// full, 11d approve, 11e reject; Figma's Undo on reject is left out: a
/// rejection is final, only a pending request can be answered,
/// participation.md § PATCH /sessions/{id}/participants/{user_id}): joined
/// people with the host first, and reserved spots. Until the deadline the host
/// also gets the join requests and, while a spot is left, Invite friends; the
/// API sends requests to the host only.
class ManageParticipantsScreen extends ConsumerWidget {
  const ManageParticipantsScreen({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The host's part goes at the deadline, also while the page is open.
    ref.watch(minuteTickProvider);
    final sessionAsync = ref.watch(sessionProvider(sessionId));
    final session = sessionAsync.value;
    final async = ref.watch(participantsProvider(sessionId));
    final participants = async.value;
    final managing = session != null && session.isHost && session.takesPeople;
    final canInvite = managing && participants != null && !participants.isFull;

    final Widget? body;
    if (session != null && participants != null) {
      body = _ParticipantsBody(
        session: session,
        participants: participants,
        managing: managing,
      );
    } else if (async.hasError || sessionAsync.hasError) {
      body = TikumLoadError(
        title: "Couldn't load who's going",
        retrying: async.isLoading || sessionAsync.isLoading,
        onRetry: () {
          if (sessionAsync.hasError) ref.invalidate(sessionProvider(sessionId));
          if (async.hasError) ref.invalidate(participantsProvider(sessionId));
        },
      );
    } else {
      body = null;
    }

    return Scaffold(
      appBar: TikumPageHeader(
        title: "Who's going",
        subtitle: sessionSubtitle(session),
      ),
      body: TikumHandoff(
        skeleton: const Padding(
          padding: TikumInsets.horizontal,
          child: TikumRowsSkeleton(TikumRowKind.person, title: true),
        ),
        child: body,
      ),
      bottomNavigationBar: canInvite
          ? TikumActionBar(
              primaryLabel: 'Invite friends',
              onPrimary: () => context.push('/session/$sessionId/invite'),
            )
          : null,
    );
  }
}

class _ParticipantsBody extends ConsumerWidget {
  const _ParticipantsBody({
    required this.session,
    required this.participants,
    required this.managing,
  });

  final Session session;
  final SessionParticipants participants;

  /// The host, until the deadline: with the requests.
  final bool managing;

  /// An answered request stays, with its answer, this long before it folds.
  static const _answerHold = Duration(milliseconds: 400);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actions = ref.read(hostActionsProvider);
    final meId = ref.watch(meProvider).value?.id;
    // The host knows their own row without waiting for /me.
    bool isMe(ParticipantEntry e) =>
        e.id == meId || (e.isHost && session.isHost);
    final p = participants;
    final requests = managing ? p.requests : const <ParticipantEntry>[];
    final full = managing && p.isFull;
    final reserved = p.reservedSlots;

    return SingleChildScrollView(
      padding: (managing && !full ? TikumInsets.pageAboveBar : TikumInsets.page)
          .copyWith(top: full ? TikumSpace.sm : 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // An answered request shows its answer, then folds; the section
          // around the last one folds with it.
          TikumAnimatedColumn(
            removeHold: _answerHold,
            children: [
              if (full)
                const TikumNotice(
                  key: ValueKey('full-notice'),
                  tone: TikumTone.neutral,
                  icon: TikumIcons.users,
                  title: 'This session is full',
                  body: 'Raise the maximum in Edit session to add more people',
                ),
              if (requests.isNotEmpty)
                TikumSectionTitle(
                  'Requests',
                  badge: requests.length,
                  key: const ValueKey('requests-title'),
                  // Requests still pending then expire (participation.md).
                  subtitle:
                      'Approve before '
                      '${dayTimeLabel(session.confirmationDeadline)}',
                ),
              for (final r in requests)
                _RequestRow(
                  key: ValueKey('request-${r.id}'),
                  entry: r,
                  canApprove: !full,
                  onAnswer: (approve) =>
                      actions.respondToRequest(session.id, r.id, approve),
                ),
            ],
          ),
          Padding(
            padding: TikumInsets.sectionHeader,
            child: Align(
              alignment: Alignment.centerLeft,
              child: TikumCountTicker(
                '${p.takenCount} of ${p.maxParticipants} spots taken',
                style: TikumText.title16Bold,
              ),
            ),
          ),
          // A newly approved person grows in.
          TikumAnimatedColumn(
            children: [
              for (final j in p.joined)
                TappableRow(
                  key: ValueKey('joined-${j.id}'),
                  onTap: isMe(j)
                      ? null
                      : () => openUserProfile(
                          context,
                          j.id,
                          user: j.user,
                          heroTag: avatarHeroTag('joined', j.id),
                        ),
                  child: TikumUserRow(
                    initials: j.user.initials,
                    photoUrl: j.user.photoUrl,
                    avatarHero: isMe(j) ? null : avatarHeroTag('joined', j.id),
                    avatarColor: isMe(j)
                        ? selfAvatarColor
                        : avatarColorFor(j.id),
                    name: isMe(j) ? '${j.user.name} (you)' : j.user.name,
                    subtitle: j.subtitle,
                    trailing: j.isHost
                        ? const TikumTag('HOST')
                        : isMe(j)
                        ? null
                        : TikumIconButton(
                            icon: TikumIcons.chat,
                            semanticLabel: 'Message ${j.user.firstName}',
                            onPressed: () => openDirectChat(context, ref, j.id),
                          ),
                  ),
                ),
            ],
          ),
          if (reserved > 0)
            TikumUserRow(
              initials: 'R',
              avatarIsSelf: true,
              name: reserved == 1
                  ? '1 reserved spot'
                  : '$reserved reserved spots',
              subtitle: reserved == 1
                  ? 'For someone joining outside Tikum'
                  : 'For people joining outside Tikum',
            ),
        ],
      ),
    );
  }
}

/// One join request. Approve and Decline make the row busy, then show
/// "✓ Approved" / "× Declined"; the list then drops the request and
/// [TikumAnimatedColumn] holds the row (this State included) before it
/// folds. The answer lives here, not in the list, because the list's
/// refetch can arrive before the answer is drawn.
class _RequestRow extends StatefulWidget {
  const _RequestRow({
    super.key,
    required this.entry,
    required this.canApprove,
    required this.onAnswer,
  });

  final ParticipantEntry entry;
  final bool canApprove;

  /// Sends the answer; throws [TikumApiException] when refused.
  final Future<void> Function(bool approve) onAnswer;

  @override
  State<_RequestRow> createState() => _RequestRowState();
}

class _RequestRowState extends State<_RequestRow> {
  /// The answer being sent, then the one that was sent.
  bool? _sending;
  bool? _answered;

  Future<void> _answer(bool approve) => runOnce(() async {
    if (_sending != null || _answered != null) return;
    setState(() => _sending = approve);
    try {
      await widget.onAnswer(approve);
      if (!mounted) return;
      setState(() {
        _sending = null;
        _answered = approve;
      });
      if (approve) TikumHaptics.success();
      if (!approve) {
        showTikumToast(
          context,
          "You declined ${widget.entry.user.firstName}'s request",
        );
      }
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() => _sending = null);
      showTikumToast(context, e.message);
    }
  }, key: ('request', widget.entry.id));

  @override
  Widget build(BuildContext context) {
    final r = widget.entry;
    final answered = _answered;
    final Widget trailing;
    if (answered != null) {
      trailing = SizedBox(
        key: const ValueKey('answered'),
        height: 48,
        child: Center(
          child: Semantics(
            label: answered ? 'Approved' : 'Declined',
            excludeSemantics: true,
            child: Text(
              answered ? '✓ Approved' : '× Declined',
              style: TikumText.body14.copyWith(
                color: answered ? context.colors.ink : context.colors.inkMuted,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
      );
    } else if (_sending != null) {
      trailing = Semantics(
        key: const ValueKey('sending'),
        label: 'Sending',
        child: SizedBox(
          width: 96,
          height: 48,
          child: Center(
            child: SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: context.colors.ink,
              ),
            ),
          ),
        ),
      );
    } else {
      trailing = TikumApproveButtons(
        key: const ValueKey('buttons'),
        onReject: () => _answer(false),
        onApprove: widget.canApprove ? () => _answer(true) : null,
      );
    }
    return TappableRow(
      onTap: () => openUserProfile(
        context,
        r.id,
        user: r.user,
        heroTag: avatarHeroTag('requests', r.id),
      ),
      child: TikumUserRow(
        initials: r.user.initials,
        avatarColor: avatarColorFor(r.id),
        photoUrl: r.user.photoUrl,
        avatarHero: avatarHeroTag('requests', r.id),
        name: r.user.name,
        subtitle: r.subtitle,
        subtitleLines: 2,
        trailing: AnimatedSwitcher(
          duration: TikumMotion.fadeOf(context, TikumMotion.short),
          reverseDuration: TikumMotion.exitOf(context, TikumMotion.short),
          child: trailing,
        ),
      ),
    );
  }
}
