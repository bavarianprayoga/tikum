import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart'
    show ParticipantEntry, Session, SessionParticipants;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/rows.dart';
import '../chats/chat_navigation.dart';
import '../users/user_widgets.dart' show TappableRow, openUserProfile;
import 'participant_avatars.dart';

/// Participants of a session (Figma 11a, 11a full, 11d approve, 11e reject;
/// Figma's Undo on reject is left out: a rejection is final, only a pending
/// request can be answered, participation.md § PATCH
/// /sessions/{id}/participants/{user_id}): joined people with the host
/// first, and reserved spots. The
/// host also gets join requests and Invite friends; the API sends requests
/// to the host only.
class ManageParticipantsScreen extends ConsumerWidget {
  const ManageParticipantsScreen({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider(sessionId)).value;
    final async = ref.watch(participantsProvider(sessionId));
    final participants = async.value;

    final Widget body;
    if (session != null && participants != null) {
      body = _ParticipantsBody(session: session, participants: participants);
    } else if (async.hasError) {
      body = const SingleChildScrollView(
        child: TikumEmptyState(
          icon: TikumIcons.alert,
          title: "Couldn't load the participants",
        ),
      );
    } else {
      body = const Center(
        child: CircularProgressIndicator(color: TikumColors.accent),
      );
    }

    return Scaffold(
      appBar: TikumPageHeader(
        title: 'Participants',
        subtitle: session == null
            ? null
            : '${session.name} · ${dayTimeLabel(session.startTime)}',
      ),
      body: body,
      bottomNavigationBar: session?.isHost == true
          ? TikumActionBar(
              primaryLabel: 'Invite friends',
              onPrimary: () => context.push('/session/$sessionId/invite'),
            )
          : null,
    );
  }
}

class _ParticipantsBody extends ConsumerWidget {
  const _ParticipantsBody({required this.session, required this.participants});

  final Session session;
  final SessionParticipants participants;

  Future<void> _approve(
    BuildContext context,
    HostActions actions,
    ParticipantEntry entry,
  ) => runOnce(() async {
    try {
      await actions.respondToRequest(session.id, entry.id, true);
    } on TikumApiException catch (e) {
      if (context.mounted) showTikumToast(context, e.message);
    }
  });

  Future<void> _reject(
    BuildContext context,
    HostActions actions,
    ParticipantEntry entry,
  ) => runOnce(() async {
    try {
      await actions.respondToRequest(session.id, entry.id, false);
      if (!context.mounted) return;
      showTikumToast(context, 'Request from ${entry.user.firstName} declined');
    } on TikumApiException catch (e) {
      if (context.mounted) showTikumToast(context, e.message);
    }
  });

  String _requestsSubtitle() {
    final spots = participants.spotsLeft;
    // Requests still pending at the deadline expire (participation.md).
    final deadline = session.isPastDeadline
        ? 'Requests expired at the deadline'
        : 'Approve before ${dayTimeLabel(session.confirmationDeadline)}';
    return spots == 0
        ? '$deadline · No spots left.'
        : '$deadline · ${spotsLeftLabel(spots)}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actions = ref.read(hostActionsProvider);
    final meId = ref.watch(meProvider).value?.id;
    // The host knows their own row without waiting for /me.
    bool isMe(ParticipantEntry e) =>
        e.id == meId || (e.isHost && session.isHost);
    final p = participants;
    final requests = p.requests;
    final full = p.isFull;
    final reserved = p.reservedSlots;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (full && requests.isNotEmpty) ...[
            TikumNotice(
              title: "Session is full, so you can't approve requests",
              body:
                  'All ${p.maxParticipants} spots are taken. Raise the '
                  'maximum in Edit session, or decline the request.',
            ),
            const SizedBox(height: 20),
          ],
          if (requests.isNotEmpty) ...[
            TikumSectionTitle(
              'Requests · ${requests.length}',
              subtitle: _requestsSubtitle(),
            ),
            const SizedBox(height: 4),
            for (final r in requests)
              TappableRow(
                key: ValueKey('request-${r.id}'),
                onTap: () => openUserProfile(context, r.id),
                child: TikumUserRow(
                  initials: r.user.initials,
                  avatarColor: avatarColorFor(r.id),
                  name: r.user.name,
                  subtitle: r.subtitle,
                  trailing: TikumApproveButtons(
                    onReject: () => _reject(context, actions, r),
                    onApprove: full || session.isPastDeadline
                        ? null
                        : () => _approve(context, actions, r),
                  ),
                ),
              ),
            const SizedBox(height: 20),
          ],
          TikumSectionTitle('Joined · ${p.takenCount} of ${p.maxParticipants}'),
          const SizedBox(height: 4),
          for (final j in p.joined)
            TappableRow(
              key: ValueKey('joined-${j.id}'),
              onTap: isMe(j) ? null : () => openUserProfile(context, j.id),
              child: TikumUserRow(
                initials: j.user.initials,
                avatarColor: isMe(j) ? selfAvatarColor : avatarColorFor(j.id),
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
