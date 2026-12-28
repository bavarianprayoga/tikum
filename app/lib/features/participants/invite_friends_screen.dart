import 'dart:async' show Timer;

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart' show inviteLink;
import '../../core/models/models.dart' show FriendEntry, Session;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/rows.dart';
import '../../core/widgets/skeleton.dart';
import 'participant_avatars.dart';

/// "board-game-night" for "Board Game Night".
/// Invite friends (Figma 11c): search, the invite link and friends who are
/// not in the session, each with Invite -> Invited.
class InviteFriendsScreen extends ConsumerStatefulWidget {
  const InviteFriendsScreen({super.key, required this.sessionId});

  final String sessionId;

  @override
  ConsumerState<InviteFriendsScreen> createState() =>
      _InviteFriendsScreenState();
}

class _InviteFriendsScreenState extends ConsumerState<InviteFriendsScreen> {
  String _query = '';

  /// Invitations sent from this screen (shown as Invited right away).
  final Set<String> _invited = {};
  final Set<String> _sending = {};
  bool _closed = false;

  /// The page under this one keeps the participants, so without this the
  /// next visit would offer Invite again.
  void _onClosed() {
    _closed = true;
    if (_invited.isEmpty) return;
    ref.read(hostActionsProvider).reloadParticipants(widget.sessionId);
  }

  Future<void> _invite(FriendEntry friend) async {
    final actions = ref.read(hostActionsProvider);
    setState(() => _sending.add(friend.id));
    try {
      await actions.invite(widget.sessionId, friend.id);
      // Too late for [_onClosed].
      if (_closed) actions.reloadParticipants(widget.sessionId);
      if (!mounted) return;
      setState(() {
        _sending.remove(friend.id);
        _invited.add(friend.id);
      });
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() => _sending.remove(friend.id));
      showTikumToast(context, e.message);
    }
  }

  String? _headerSubtitle(Session? s) {
    if (s == null) return null;
    final spots = s.spotsLeft;
    return '${s.name} · ${spots == 0 ? 'Full' : spotsLeftLabel(spots)}';
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider(widget.sessionId)).value;
    // Friend only sessions have no invite link (architecture.md § Calendar
    // and share). Individual invitations always belong to their friend row.
    final link = session == null || session.isFriendOnly
        ? null
        : inviteLink(session);
    final async = ref.watch(friendsProvider(widget.sessionId));
    final friends = async.value;

    final q = _query.trim().toLowerCase();
    final shown = [
      for (final f in friends ?? const <FriendEntry>[])
        if (q.isEmpty ||
            f.user.name.toLowerCase().contains(q) ||
            f.user.username.toLowerCase().contains(q))
          f,
    ];

    final Widget? list;
    if (friends == null) {
      list = async.hasError
          ? TikumLoadError(
              title: "Couldn't load your friends",
              centered: false,
              retrying: async.isLoading,
              // The list is made of these two.
              onRetry: () => ref
                ..invalidate(friendsListProvider)
                ..invalidate(participantsProvider(widget.sessionId)),
            )
          : null;
    } else if (shown.isEmpty) {
      list = TikumEmptyState(
        icon: TikumIcons.users,
        title: q.isNotEmpty
            ? 'No friends match "${_query.trim()}"'
            : ref.watch(friendsListProvider).value?.isEmpty ?? false
            ? 'No friends yet'
            : 'All your friends are already in this session',
      );
    } else {
      list = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final f in shown)
            TikumUserRow(
              key: ValueKey('friend-${f.id}'),
              initials: f.user.initials,
              avatarColor: avatarColorFor(f.id),
              photoUrl: f.user.photoUrl,
              name: f.user.name,
              subtitle: f.nextSessionLabel,
              trailing: _InviteButton(
                invited: f.invited || _invited.contains(f.id),
                sending: _sending.contains(f.id),
                onPressed: () => _invite(f),
              ),
            ),
        ],
      );
    }

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _onClosed();
      },
      child: Scaffold(
        appBar: TikumPageHeader(
          title: 'Invite friends',
          subtitle: _headerSubtitle(session),
        ),
        body: SingleChildScrollView(
          padding: link == null ? TikumInsets.page : TikumInsets.pageAboveBar,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TikumSearchField(
                hint: 'Search friends',
                onChanged: (value) => setState(() => _query = value),
              ),
              if (link != null) ...[
                const SizedBox(height: TikumSpace.lg),
                _InviteLinkBox(
                  link: link,
                  requestPrivacy: session!.isRequestPrivacy,
                ),
              ],
              const TikumSectionTitle('Friends you can invite'),
              TikumHandoff(
                skeleton: const TikumRowsSkeleton(TikumRowKind.person),
                child: list,
              ),
            ],
          ),
        ),
        bottomNavigationBar: link == null ? null : _CopyLinkBar(link: link),
      ),
    );
  }
}

class _InviteButton extends StatelessWidget {
  const _InviteButton({
    required this.invited,
    required this.sending,
    required this.onPressed,
  });

  final bool invited;
  final bool sending;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    // Bounded width: the button's label is Flexible, and a row's trailing
    // child gets unbounded width otherwise.
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: tikumSlotWidth(context, 110)),
      child: TikumButton(
        label: 'Invite',
        doneLabel: 'Invited',
        done: invited,
        busy: sending,
        variant: TikumButtonVariant.secondary,
        size: TikumButtonSize.small,
        expand: false,
        onPressed: invited || sending ? null : onPressed,
      ),
    );
  }
}

class _CopyLinkBar extends StatefulWidget {
  const _CopyLinkBar({required this.link});

  final String link;

  @override
  State<_CopyLinkBar> createState() => _CopyLinkBarState();
}

class _CopyLinkBarState extends State<_CopyLinkBar> {
  /// Runs while the button says "Copied", then it offers the copy again.
  Timer? _copied;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.link));
    if (!mounted) return;
    _copied?.cancel();
    setState(() {
      _copied = Timer(const Duration(seconds: 2), () {
        setState(() => _copied = null);
      });
    });
  }

  @override
  void dispose() {
    _copied?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TikumActionBar(
    primaryLabel: 'Copy link',
    primaryDoneLabel: 'Copied',
    primaryDone: _copied != null,
    onPrimary: _copy,
  );
}

class _InviteLinkBox extends StatelessWidget {
  const _InviteLinkBox({required this.link, required this.requestPrivacy});

  final String link;
  final bool requestPrivacy;

  @override
  Widget build(BuildContext context) {
    final note = requestPrivacy
        ? 'People who open it still need your approval'
        : 'Anyone with the link can join';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.colors.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: TikumIcon(TikumIcons.link, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: TikumSpace.xs,
              children: [
                const Text('Invite link', style: TikumText.body14Medium),
                Text(
                  '${link.replaceFirst(RegExp('^https?://'), '')}\n$note',
                  style: TikumText.body12.copyWith(
                    color: context.colors.inkMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
