import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart' show ShareParams, SharePlus;

import '../../core/format.dart' show profileLink;
import '../../core/haptics.dart';
import '../../core/models/models.dart'
    show Category, ProfileSummary, Relationship, SessionSummary;
import '../../core/pending.dart'
    show Loaded, pendingRelationshipsProvider, removedProvider;
import '../../core/providers.dart'
    show
        SocialActions,
        TikumApiException,
        sessionProvider,
        socialActionsProvider,
        userProfileProvider;
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart'
    show TikumChip, TikumChipSize, TikumChipStyle;
import '../../core/widgets/undo_toasts.dart' show UndoToasts;
import '../sessions/my_sessions_screen.dart' show SessionRow;

/// Runs [action]; shows [message] (with an optional Undo-style action) as a
/// toast, or the API error. Returns true on success. [key] is [runOnce]'s:
/// give one (the action and the person's id) on rows.
Future<bool> runWithToast(
  BuildContext context,
  Future<Object?> Function() action, {
  Object? key,
  String? message,
  String? actionLabel,
  VoidCallback? onAction,
}) async {
  var ok = false;
  await runOnce(() async {
    try {
      await action();
      ok = true;
      if (context.mounted && message != null) {
        showTikumToast(
          context,
          message,
          actionLabel: actionLabel,
          onAction: onAction,
        );
      }
    } on TikumApiException catch (e) {
      if (context.mounted) showTikumToast(context, e.message);
    }
  }, key: key);
  return ok;
}

/// Declines the friend request [id] once Undo is gone. It can be in Friends,
/// Notifications and a profile: all of them hide it at once, and none offers
/// Accept while it waits.
Future<bool> declineFriendRequest(WidgetRef ref, UndoToasts owner, String id) {
  final social = ref.read(socialActionsProvider);
  return ref
      .read(removedProvider.notifier)
      .remove(
        id,
        () => owner.deferWithUndo(
          'Friend request declined',
          () => social.endFriendRequest(id),
        ),
      );
}

/// Shows [next] for [user] at once and runs [action]; a refusal changes it
/// back and says why. [list] is the list the user was tapped in, if any.
Future<bool> changeRelationship(
  BuildContext context,
  WidgetRef ref,
  ProfileSummary user,
  Relationship next,
  Future<void> Function(SocialActions social) action, {
  Loaded? list,
  required String message,
}) {
  final social = ref.read(socialActionsProvider);
  final pending = ref.read(pendingRelationshipsProvider.notifier);
  return runWithToast(
    context,
    () => pending.hold(
      user.id,
      next,
      () => action(social),
      shownBy: [?list, userProfileProvider(user.id)],
    ),
    key: ('friendship', user.id),
    message: message,
  );
}

Future<bool> sendFriendRequest(
  BuildContext context,
  WidgetRef ref,
  ProfileSummary user, {
  Loaded? list,
}) => changeRelationship(
  context,
  ref,
  user,
  Relationship.requestSent,
  (social) => social.sendFriendRequest(user.id),
  list: list,
  message: 'Friend request sent',
);

/// Accepts the request [id] of [user].
Future<void> acceptFriendRequest(
  BuildContext context,
  WidgetRef ref,
  ProfileSummary user,
  String id, {
  Loaded? list,
}) async {
  final accepted = await changeRelationship(
    context,
    ref,
    user,
    Relationship.friends,
    (social) => social.acceptFriend(id),
    list: list,
    message: 'You and ${user.firstName} are now friends',
  );
  if (accepted) TikumHaptics.success();
}

/// Cancels my request [id] to [user] once confirmed.
Future<void> cancelFriendRequest(
  BuildContext context,
  WidgetRef ref,
  ProfileSummary user,
  String id,
) => _endFriendship(
  context,
  ref,
  user,
  id,
  confirm: confirmCancelFriendRequest,
  end: (social) => social.endFriendRequest(id),
  message: 'Friend request cancelled',
);

/// Ends the friendship [id] with [user] once confirmed.
Future<void> unfriend(
  BuildContext context,
  WidgetRef ref,
  ProfileSummary user,
  String id,
) => _endFriendship(
  context,
  ref,
  user,
  id,
  confirm: confirmUnfriend,
  end: (social) => social.unfriend(id),
  message: 'You unfriended ${user.firstName}',
);

/// It's gone from every page at once, and a refusal brings it back.
Future<void> _endFriendship(
  BuildContext context,
  WidgetRef ref,
  ProfileSummary user,
  String id, {
  required Future<bool> Function(BuildContext context, String name) confirm,
  required Future<void> Function(SocialActions social) end,
  required String message,
}) async {
  if (!await confirm(context, user.firstName) || !context.mounted) return;
  final social = ref.read(socialActionsProvider);
  await ref
      .read(removedProvider.notifier)
      .remove(
        id,
        () => runWithToast(
          context,
          () => end(social),
          key: ('friendship', user.id),
          message: message,
        ),
      );
}

/// What a list passes to '/user/:id': the person as the list showed them, so
/// the page opens with their photo and name, and the avatar's Hero tag.
class ProfileRouteExtra {
  const ProfileRouteExtra({required this.user, required this.heroTag});

  final ProfileSummary user;
  final Object heroTag;
}

/// The Hero tag of [userId]'s avatar in [list], which names the list: the
/// same person can be in two lists of one screen.
String avatarHeroTag(String list, String userId) => 'avatar/$list/$userId';

/// Opens a person's profile ('/user/:id'). From a row that shows [user], the
/// avatar tagged [heroTag] grows into the profile's photo.
void openUserProfile(
  BuildContext context,
  String userId, {
  ProfileSummary? user,
  Object? heroTag,
}) => context.push(
  '/user/$userId',
  extra: user == null || heroTag == null
      ? null
      : ProfileRouteExtra(user: user, heroTag: heroTag),
);

/// A small button for a person row's trailing slot. The width is bounded
/// because TikumButton's label is Flexible and a row's trailing child
/// otherwise gets unbounded width.
class RowButton extends StatelessWidget {
  const RowButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;

  /// Working: a spinner replaces the label ([TikumButton.busy]).
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: tikumSlotWidth(context, 110)),
      child: TikumButton(
        label: label,
        variant: TikumButtonVariant.secondary,
        size: TikumButtonSize.small,
        expand: false,
        busy: busy,
        onPressed: onPressed,
      ),
    );
  }
}

/// The friend button of a profile and of person rows. How I relate to [user]
/// sets its label and what a tap does, the same everywhere. It changes the
/// moment it's tapped, and a refusal changes it back and says why (a toast).
/// It is one button throughout, morphing in place from one answer to the
/// next.
class FriendButton extends ConsumerWidget {
  const FriendButton(
    this.user, {
    super.key,
    required this.friendshipId,
    this.list,
  });

  final ProfileSummary user;

  /// Our friendship or request, to accept, cancel or end it.
  final String? friendshipId;

  /// The list with this row. Null on the profile, where the button is
  /// larger, has an icon, and is filled when it asks for a tap.
  final Loaded? list;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = friendshipId;
    final removed = ref.watch(removedProvider).contains(id);
    final held = ref.watch(pendingRelationshipsProvider)[user.id];
    final (label, icon, asks, action) = switch (removed
        ? Relationship.none
        : held ?? user.relationship) {
      Relationship.none => (
        'Add friend',
        TikumIcons.userPlus,
        true,
        () => sendFriendRequest(context, ref, user, list: list),
      ),
      Relationship.requestSent => (
        'Requested',
        TikumIcons.clock,
        false,
        () => cancelFriendRequest(context, ref, user, id!),
      ),
      Relationship.requestReceived => (
        'Accept',
        null,
        true,
        () => acceptFriendRequest(context, ref, user, id!, list: list),
      ),
      Relationship.friends => (
        'Friends',
        TikumIcons.check,
        false,
        () => unfriend(context, ref, user, id!),
      ),
      Relationship.blocked => (
        'Unblock',
        null,
        false,
        () => changeRelationship(
          context,
          ref,
          user,
          Relationship.none,
          (social) => social.unblock(user.id),
          list: list,
          message: '${user.firstName} unblocked',
        ),
      ),
    };
    // Off while a decline waits for Undo. Otherwise a tap during a change
    // does nothing, so the button doesn't dim while it's sent.
    final onPressed =
        removed && user.relationship == Relationship.requestReceived
        ? null
        : removed || held != null
        ? () {}
        : action;
    if (list != null) return RowButton(label: label, onPressed: onPressed);
    return TikumButton(
      label: label,
      icon: icon,
      variant: asks ? TikumButtonVariant.primary : TikumButtonVariant.secondary,
      size: TikumButtonSize.medium,
      onPressed: onPressed,
    );
  }
}

/// Makes a person row tappable without changing its look.
class TappableRow extends StatelessWidget {
  const TappableRow({super.key, required this.onTap, required this.child});

  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(onTap: onTap, child: child),
    );
  }
}

/// A session someone hosts next, on their profile. Profiles embed a
/// SessionSummary, so the row shows once the full Session (fee, spots) has
/// loaded.
class HostedSessionRow extends ConsumerWidget {
  const HostedSessionRow({super.key, required this.session});

  final SessionSummary session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider(session.id)).value;
    return s == null ? const SizedBox.shrink() : SessionRow(s, withDay: true);
  }
}

/// "Cancel your friend request to $name?" (Keep / Cancel request). Returns true to cancel.
Future<bool> confirmCancelFriendRequest(
  BuildContext context,
  String name,
) async {
  final result = await showTikumDialog<bool>(
    context,
    builder: (dialogContext) => TikumDialog(
      title: 'Cancel your friend request to $name?',
      body: "They won't be notified",
      cancelLabel: 'Keep request',
      confirmLabel: 'Cancel request',
      onConfirm: () => Navigator.of(dialogContext).pop(true),
    ),
  );
  return result == true;
}

/// "Unfriend $name?" (Cancel / Unfriend). Returns true to unfriend.
Future<bool> confirmUnfriend(BuildContext context, String name) async {
  final result = await showTikumDialog<bool>(
    context,
    builder: (dialogContext) => TikumDialog(
      title: 'Unfriend $name?',
      body: "They won't be notified",
      confirmLabel: 'Unfriend',
      onConfirm: () => Navigator.of(dialogContext).pop(true),
    ),
  );
  return result == true;
}

/// Opens the share sheet with a person's name, username and profile link:
/// "Share profile" on my profile and in the ⋯ menu of someone else's.
Future<void> shareProfile(
  BuildContext context, {
  required String id,
  required String name,
  required String username,
}) async {
  final text = '$name (@$username) on Tikum\n${profileLink(id)}';
  try {
    await SharePlus.instance.share(ShareParams(text: text));
  } catch (_) {
    if (context.mounted) {
      showTikumToast(context, "Couldn't share the profile. Try again.");
    }
  }
}

/// Someone's interests on a profile, as chips that do nothing.
Widget interestChips(List<Category> interests) => Wrap(
  spacing: 8,
  runSpacing: 8,
  children: [
    for (final c in interests)
      TikumChip(
        label: c.name,
        selected: true,
        style: TikumChipStyle.category,
        size: TikumChipSize.small,
        categorySlug: c.slug,
        onTap: null,
      ),
  ],
);
