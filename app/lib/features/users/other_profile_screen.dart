import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/haptics.dart';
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
import '../../core/widgets/undo_toasts.dart';
import '../chats/chat_navigation.dart';
import '../participants/participant_avatars.dart';
import 'friend_removals.dart';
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

class _OtherProfileScreenState extends ConsumerState<OtherProfileScreen>
    with UndoToasts {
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
      body = _ProfileBody(
        profile: profile,
        heroTag: from?.heroTag,
        onUnfriend: () {
          final id = profile.friendshipId;
          if (id != null) {
            ref
                .read(friendRemovalsProvider.notifier)
                .remove(this, id, friend: profile);
          }
        },
      );
    } else if (profile == null && async.hasError) {
      body = TikumLoadError(
        title: "Couldn't load this profile",
        onRetry: () => ref.invalidate(userProfileProvider(userId)),
        retrying: async.isLoading,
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
  const _ProfileBody({
    required this.profile,
    required this.onUnfriend,
    this.heroTag,
  });

  final UserProfile profile;
  final VoidCallback onUnfriend;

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
      key: ('block', profile.id),
    );
    if (!ok || !context.mounted) return;
    final message = '$name blocked';
    if (!context.canPop()) {
      showTikumToast(context, message);
      return;
    }
    unawaited(toastAfterLeaving(Navigator.of(context), message));
    context.pop();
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
      padding: TikumInsets.page,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            children: [
              TikumAvatar(
                p.user.initials,
                size: 88,
                color: avatarColorFor(p.id),
                photoUrl: p.user.photoUrl,
                heroTag: heroTag,
              ),
              const SizedBox(height: TikumSpace.lg),
              Text(
                p.name,
                textAlign: TextAlign.center,
                style: TikumText.title20.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: TikumSpace.xs),
              Text(
                p.handleLine,
                textAlign: TextAlign.center,
                style: TikumText.body14.copyWith(
                  color: context.colors.inkMuted,
                ),
              ),
              if (p.mutualFriends.isNotEmpty) ...[
                const SizedBox(height: TikumSpace.sm),
                _MutualFriends(p),
              ],
            ],
          ),
          const SizedBox(height: TikumSpace.lg),
          Row(
            spacing: TikumSpace.md,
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
                          "$name's friends list is private",
                        ),
                ),
              ),
            ],
          ),
          const SizedBox(height: TikumSpace.lg),
          _ProfileActions(profile: p, onUnfriend: onUnfriend),
          if (p.interests.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const TikumSectionTitle('Interests'),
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
              children: [
                const TikumSectionTitle('Hosting soon'),
                for (final (i, s) in p.hostingSoon.indexed) ...[
                  if (i > 0) const SizedBox(height: TikumSpace.sm),
                  HostedSessionRow(session: s),
                ],
              ],
            ),
          const SizedBox(height: TikumSpace.lg),
          Wrap(
            spacing: TikumSpace.xl,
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

/// Message and the friendship action. The latter changes the moment
/// it is tapped; a refusal changes it back and says why (a toast). Both stay
/// the same buttons: Add friend morphs into Requested in place, and when the
/// action turns destructive the two slide past each other, so it sits on
/// the left and Message, now primary, on the right.
class _ProfileActions extends ConsumerStatefulWidget {
  const _ProfileActions({required this.profile, required this.onUnfriend});

  final UserProfile profile;
  final VoidCallback onUnfriend;

  @override
  ConsumerState<_ProfileActions> createState() => _ProfileActionsState();
}

class _ProfileActionsState extends ConsumerState<_ProfileActions> {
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
  /// [haptic]: a light tap once it worked (an accepted request).
  Future<void> _change(
    _Friendship next,
    Future<Object?> Function(SocialActions social) action, {
    required String message,
    bool haptic = false,
  }) async {
    if (_tapped != null) return;
    setState(() => _tapped = next);
    final social = ref.read(socialActionsProvider);
    final ok = await runWithToast(
      context,
      () => action(social),
      key: ('friendship', _profile.id),
      message: message,
    );
    if (ok && haptic) TikumHaptics.success();
    if (ok && mounted) {
      // The profile reloads: until then it still has the old answer.
      await ref
          .read(userProfileProvider(_profile.id).future)
          .then((_) {}, onError: (Object _) {});
    }
    if (mounted) setState(() => _tapped = null);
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
    final removing = ref.watch(friendRemovalsProvider).contains(p.friendshipId);
    final shown = removing ? _Friendship.none : _tapped ?? _saved;
    // Every answer but Friends is this one button, so it morphs in place.
    const morphs = ValueKey('friendship-button');
    final button = switch (shown) {
      _Friendship.blocked => TikumButton(
        key: morphs,
        label: 'Unblock',
        variant: TikumButtonVariant.secondary,
        size: TikumButtonSize.medium,
        onPressed: () => _change(
          _Friendship.none,
          (social) => social.unblock(p.id),
          message: '${p.firstName} unblocked',
        ),
      ),
      _Friendship.friends => TikumTextButton(
        key: const ValueKey('friends'),
        label: 'Friends',
        icon: TikumIcons.check,
        tone: TikumTone.alert,
        onPressed: _tapped == null ? widget.onUnfriend : null,
      ),
      _Friendship.requested => TikumButton(
        key: morphs,
        label: 'Requested',
        variant: TikumButtonVariant.secondaryDestructive,
        size: TikumButtonSize.medium,
        onPressed: _cancelRequest,
      ),
      _Friendship.asksMe => TikumButton(
        key: morphs,
        label: 'Accept',
        size: TikumButtonSize.medium,
        onPressed: () => _change(
          _Friendship.friends,
          (social) => social.acceptFriend(p.friendshipId ?? p.id),
          message: 'You and ${p.firstName} are now friends',
          haptic: true,
        ),
      ),
      _Friendship.none => TikumButton(
        key: morphs,
        label: 'Add friend',
        icon: TikumIcons.userPlus,
        size: TikumButtonSize.medium,
        onPressed: removing
            ? null
            : () => _change(
                _Friendship.requested,
                (social) => social.sendFriendRequest(p.id),
                message: 'Friend request sent',
              ),
      ),
    };
    final destructive =
        shown == _Friendship.friends || shown == _Friendship.requested;
    final message = TikumButton(
      label: 'Message',
      variant: destructive
          ? TikumButtonVariant.primary
          : TikumButtonVariant.secondary,
      size: TikumButtonSize.medium,
      onPressed: p.isBlocked ? null : () => openDirectChat(context, ref, p.id),
    );
    return _SwapRow(
      swapped: destructive,
      start: message,
      // Friends is a text button: it crossfades with the others.
      end: AnimatedSwitcher(
        duration: TikumMotion.fadeOf(context, TikumMotion.short),
        reverseDuration: TikumMotion.exitOf(context, TikumMotion.short),
        layoutBuilder: (current, previous) => Stack(
          fit: StackFit.passthrough,
          alignment: Alignment.center,
          children: [...previous, ?current],
        ),
        child: button,
      ),
    );
  }
}

/// [start] and [end] side by side in equal halves, [end] first when
/// [swapped]. A change slides each past the other, so both stay the same
/// buttons.
class _SwapRow extends StatelessWidget {
  const _SwapRow({
    required this.swapped,
    required this.start,
    required this.end,
  });

  final bool swapped;
  final Widget start, end;

  @override
  Widget build(BuildContext context) {
    const gap = TikumSpace.md;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: swapped ? 1.0 : 0.0),
      duration: TikumMotion.of(context, TikumMotion.medium),
      curve: TikumMotion.standard,
      builder: (context, t, _) {
        // Across one half and the gap: the fraction moves it by its own
        // width, the offset by the gap.
        Widget slide(Widget child, double toward) {
          final d = (rtl ? -toward : toward) * t;
          return Transform.translate(
            offset: Offset(d * gap, 0),
            child: FractionalTranslation(
              translation: Offset(d, 0),
              child: child,
            ),
          );
        }

        return Row(
          spacing: gap,
          children: [
            Expanded(child: slide(start, 1)),
            Expanded(child: slide(end, -1)),
          ],
        );
      },
    );
  }
}
