import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart' show UserProfile;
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
import '../../core/widgets/rows.dart';
import '../../core/widgets/skeleton.dart';
import '../chats/chat_navigation.dart';
import '../participants/participant_avatars.dart';
import 'profile_screen.dart';
import 'report_sheet.dart';
import 'user_widgets.dart';

/// Another person's profile ('/user/:id', Figma 2c): stats, friend button
/// (Friends / Add friend / Requested / Accept), Message, interests, the
/// sessions they host next, and Report / Block. My own id shows
/// [ProfileScreen].
class OtherProfileScreen extends ConsumerStatefulWidget {
  const OtherProfileScreen({super.key, required this.userId, this.from});

  final String userId;

  /// The person as the list that opened the page showed them: their avatar
  /// grows into this page's photo.
  final ProfileRouteExtra? from;

  @override
  ConsumerState<OtherProfileScreen> createState() => _OtherProfileScreenState();
}

class _OtherProfileScreenState extends ConsumerState<OtherProfileScreen> {
  /// The page opened before the profile was loaded, so the avatar flies to
  /// the skeleton's photo.
  late final bool _opensOnSkeleton =
      widget.from != null &&
      ref.read(userProfileProvider(widget.userId)).value == null;

  /// The route's animation, until the page has arrived.
  Animation<double>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_opensOnSkeleton || _route != null) return;
    _route = ModalRoute.of(context)?.animation;
    _route?.addStatusListener(_onRoute);
  }

  void _onRoute(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) setState(() {});
  }

  @override
  void dispose() {
    _route?.removeStatusListener(_onRoute);
    super.dispose();
  }

  /// The photo the avatar flies to stays until it has landed: a profile that
  /// loads faster than that waits for it.
  bool get _landed =>
      !_opensOnSkeleton || _route?.status != AnimationStatus.forward;

  @override
  Widget build(BuildContext context) {
    final userId = widget.userId;
    final meId = ref.watch(meProvider).value?.id;
    if (meId != null && meId == userId) return const ProfileScreen();

    final async = ref.watch(userProfileProvider(userId));
    final profile = async.value;
    if (profile != null && profile.id == meId) return const ProfileScreen();

    final from = widget.from;
    final Widget? body;
    if (profile != null && _landed) {
      body = _ProfileBody(profile: profile, heroTag: from?.heroTag);
    } else if (profile == null && async.hasError) {
      body = const SingleChildScrollView(
        child: TikumEmptyState(
          icon: TikumIcons.alert,
          title: "Couldn't load this profile",
        ),
      );
    } else {
      body = null;
    }

    return Scaffold(
      appBar: const TikumPageHeader(title: 'Profile'),
      body: TikumHandoff(
        skeleton: TikumOtherProfileSkeleton(
          avatar: from == null
              ? null
              : TikumAvatar(
                  from.user.initials,
                  size: 88,
                  color: avatarColorFor(userId),
                  photoUrl: from.user.photoUrl,
                  heroTag: from.heroTag,
                ),
          name: from?.user.name,
          handle: from == null ? null : '@${from.user.username}',
        ),
        child: body,
      ),
    );
  }
}

class _ProfileBody extends ConsumerWidget {
  const _ProfileBody({required this.profile, this.heroTag});

  final UserProfile profile;

  /// [TikumAvatar.heroTag] of the photo.
  final Object? heroTag;

  // ------------------------------------------------------------ safety

  Future<void> _confirmBlock(BuildContext context, WidgetRef ref) async {
    final name = profile.firstName;
    final block = await showTikumDialog<bool>(
      context,
      builder: (dialogContext) => TikumDialog(
        title: 'Block $name?',
        body: blockDialogMessage,
        confirmLabel: 'Block',
        onConfirm: () => Navigator.of(dialogContext).pop(true),
      ),
    );
    if (block != true || !context.mounted) return;
    final ok = await runWithToast(
      context,
      () => ref.read(socialActionsProvider).block(profile.id),
      message: '$name blocked',
    );
    if (ok && context.mounted && context.canPop()) context.pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = profile;
    final name = p.firstName;

    // A count opens its sessions, a 0 too (the page shows an empty state);
    // not for someone I blocked (their lists read empty).
    VoidCallback? openSessions(String tab) => p.isBlocked
        ? null
        : () => context.push('/user/${p.id}/sessions?tab=$tab');

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Column(
            spacing: 4,
            children: [
              TikumAvatar(
                p.user.initials,
                size: 88,
                color: avatarColorFor(p.id),
                photoUrl: p.user.photoUrl,
                heroTag: heroTag,
              ),
              const SizedBox(height: 6),
              Text(
                p.name,
                textAlign: TextAlign.center,
                style: TikumText.title20.copyWith(fontWeight: FontWeight.w700),
              ),
              Text(
                p.handleLine,
                textAlign: TextAlign.center,
                style: TikumText.body14.copyWith(
                  color: context.colors.inkMuted,
                ),
              ),
              if (p.mutualFriends.isNotEmpty) ...[
                const SizedBox(height: 4),
                _MutualFriends(p),
              ],
            ],
          ),
          Row(
            spacing: 10,
            children: [
              Expanded(
                child: TikumStat(
                  value: p.attendedLabel,
                  label: 'attended',
                  card: true,
                  onTap: openSessions('attended'),
                ),
              ),
              Expanded(
                child: TikumStat(
                  value: '${p.user.hostedCount ?? 0}',
                  label: 'hosted',
                  card: true,
                  onTap: openSessions('hosted'),
                ),
              ),
              Expanded(
                child: TikumStat(
                  value: '${p.friendsCount}',
                  label: p.friendsCount == 1 ? 'friend' : 'friends',
                  card: true,
                  // My own block hides the list too; no lock for that.
                  locked: !p.canSeeFriends && !p.isBlocked,
                  onTap: p.canSeeFriends
                      ? () => context.push('/user/${p.id}/friends')
                      : p.isBlocked
                      ? null
                      : () => showTikumToast(
                          context,
                          "$name's friends list is hidden",
                        ),
                ),
              ),
            ],
          ),
          Row(
            spacing: 10,
            children: [
              Expanded(child: _FriendButton(profile: p)),
              Expanded(
                child: TikumButton(
                  label: 'Message',
                  variant: TikumButtonVariant.secondary,
                  size: TikumButtonSize.medium,
                  onPressed: p.isBlocked
                      ? null
                      : () => openDirectChat(context, ref, p.id),
                ),
              ),
            ],
          ),
          if (p.interests.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                const Text('Interests', style: TikumText.title16Bold),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in p.interests)
                      TikumChip(
                        label: c.name,
                        selected: true,
                        style: TikumChipStyle.category,
                        size: TikumChipSize.small,
                        categorySlug: c.slug,
                        onTap: null,
                      ),
                  ],
                ),
              ],
            ),
          if (p.hostingSoon.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                const Text('Hosting soon', style: TikumText.title16Bold),
                for (final s in p.hostingSoon) HostedSessionRow(session: s),
              ],
            ),
          Wrap(
            spacing: 24,
            children: [
              TikumTextButton(
                label: 'Report $name',
                icon: TikumIcons.flag,
                tone: TikumTone.alert,
                onPressed: () => showReportSheet(
                  context,
                  ref,
                  target: ReportTarget.user(userId: p.id, name: name),
                ),
              ),
              if (!p.isBlocked)
                TikumTextButton(
                  label: 'Block $name',
                  icon: TikumIcons.ban,
                  tone: TikumTone.alert,
                  onPressed: () => _confirmBlock(context, ref),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Friends with Dimas, Tika and 3 others" with their avatars, like a
/// "Followed by" line. Opens the friends list when I may see it.
class _MutualFriends extends StatelessWidget {
  const _MutualFriends(this.profile);

  final UserProfile profile;

  static const double _ringed = 32; // 28 avatar + 2px Canvas ring each side
  static const double _step = _ringed - 8; // 8px overlap

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final friends = p.mutualFriends;
    final line = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: SizedBox(
              width: _ringed + (friends.length - 1) * _step,
              height: _ringed,
              child: Stack(
                children: [
                  for (var i = 0; i < friends.length; i++)
                    Positioned(
                      left: i * _step,
                      top: 0,
                      child: Container(
                        width: _ringed,
                        height: _ringed,
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: context.colors.canvas,
                          shape: BoxShape.circle,
                        ),
                        child: TikumAvatar(
                          friends[i].initials,
                          size: 28,
                          color: avatarColorFor(friends[i].id),
                          photoUrl: friends[i].photoUrl,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              p.mutualFriendsLine!,
              style: TikumText.body13.copyWith(color: context.colors.inkMuted),
            ),
          ),
        ],
      ),
    );
    if (!p.canSeeFriends) return Center(child: line);
    return Center(
      child: Semantics(
        button: true,
        child: TappableRow(
          onTap: () => context.push('/user/${p.id}/friends'),
          child: line,
        ),
      ),
    );
  }
}

/// What the profile's friend button says.
enum _Friendship { none, requested, asksMe, friends, blocked }

/// Add friend, Requested, Accept, Friends or Unblock. It changes the moment
/// it is tapped; a refusal changes it back and says why (a toast).
class _FriendButton extends ConsumerStatefulWidget {
  const _FriendButton({required this.profile});

  final UserProfile profile;

  @override
  ConsumerState<_FriendButton> createState() => _FriendButtonState();
}

class _FriendButtonState extends ConsumerState<_FriendButton> {
  /// Shown from the tap until the profile has loaded again.
  _Friendship? _tapped;

  UserProfile get _profile => widget.profile;

  _Friendship get _saved => _profile.isBlocked
      ? _Friendship.blocked
      : _profile.isFriend
      ? _Friendship.friends
      : _profile.isRequestedByMe
      ? _Friendship.requested
      : _profile.hasRequestedMe
      ? _Friendship.asksMe
      : _Friendship.none;

  /// Shows [next] at once, runs [action], then goes by the profile again.
  Future<void> _change(
    _Friendship next,
    Future<Object?> Function(SocialActions social) action, {
    required String message,
  }) async {
    if (_tapped != null) return;
    setState(() => _tapped = next);
    final social = ref.read(socialActionsProvider);
    final ok = await runWithToast(
      context,
      () => action(social),
      message: message,
    );
    if (ok && mounted) {
      // The profile reloads: until then it still has the old answer.
      await ref
          .read(userProfileProvider(_profile.id).future)
          .then((_) {}, onError: (Object _) {});
    }
    if (mounted) setState(() => _tapped = null);
  }

  // DELETE /friends/{id} takes the friendship's id, not the user's. It
  // can't be undone (social.md).
  Future<void> _unfriend() async {
    final name = _profile.firstName;
    final friendshipId = _profile.friendshipId;
    if (!await confirmUnfriend(context, name) ||
        !mounted ||
        friendshipId == null) {
      return;
    }
    await _change(
      _Friendship.none,
      (social) => social.declineOrRemoveFriend(friendshipId),
      message: 'You unfriended $name',
    );
  }

  Future<void> _cancelRequest() async {
    final friendshipId = _profile.friendshipId;
    if (!await confirmCancelFriendRequest(context, _profile.firstName) ||
        !mounted ||
        friendshipId == null) {
      return;
    }
    await _change(
      _Friendship.none,
      (social) => social.declineOrRemoveFriend(friendshipId),
      message: 'Friend request cancelled',
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = _profile;
    final shown = _tapped ?? _saved;
    final button = switch (shown) {
      _Friendship.blocked => TikumButton(
        label: 'Unblock',
        variant: TikumButtonVariant.secondary,
        size: TikumButtonSize.medium,
        onPressed: () => _change(
          _Friendship.none,
          (social) => social.unblock(p.id),
          message: '${p.firstName} unblocked',
        ),
      ),
      _Friendship.friends => TikumButton(
        label: 'Friends',
        icon: TikumIcons.check,
        size: TikumButtonSize.medium,
        onPressed: _unfriend,
      ),
      _Friendship.requested => TikumButton(
        label: 'Requested',
        variant: TikumButtonVariant.secondary,
        size: TikumButtonSize.medium,
        onPressed: _cancelRequest,
      ),
      _Friendship.asksMe => TikumButton(
        label: 'Accept',
        size: TikumButtonSize.medium,
        onPressed: () => _change(
          _Friendship.friends,
          (social) => social.acceptFriend(p.friendshipId ?? p.id),
          message: 'You and ${p.firstName} are now friends',
        ),
      ),
      _Friendship.none => TikumButton(
        label: 'Add friend',
        icon: TikumIcons.userPlus,
        size: TikumButtonSize.medium,
        onPressed: () => _change(
          _Friendship.requested,
          (social) => social.sendFriendRequest(p.id),
          message: 'Friend request sent',
        ),
      ),
    };
    return AnimatedSwitcher(
      duration: TikumMotion.fadeOf(context, TikumMotion.short),
      child: KeyedSubtree(key: ValueKey(shown), child: button),
    );
  }
}
