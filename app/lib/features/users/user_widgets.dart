import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart' show ProfileSummary, SessionSummary;
import '../../core/providers.dart' show TikumApiException, sessionProvider;
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/ticket.dart';
import '../sessions/my_sessions_screen.dart' show listNoteOf, listStatusOf;

/// Runs [action]; shows [message] (with an optional Undo-style action) as a
/// toast, or the API error. Returns true on success.
Future<bool> runWithToast(
  BuildContext context,
  Future<Object?> Function() action, {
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
  });
  return ok;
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
    this.variant = TikumButtonVariant.secondary,
    this.maxWidth = 110,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final TikumButtonVariant variant;
  final double maxWidth;

  /// Working: a spinner replaces the label ([TikumButton.busy]).
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: TikumButton(
        label: label,
        variant: variant,
        size: TikumButtonSize.small,
        expand: false,
        busy: busy,
        onPressed: onPressed,
      ),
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

/// A session someone hosts, as a TikumSessionListRow (profile "Hosting").
/// Future days show the date ("Sat 15 Nov") under the start time. Profiles
/// embed a SessionSummary, so the row reads the full Session (fee, spots)
/// and shows once it has loaded.
class HostedSessionRow extends ConsumerWidget {
  const HostedSessionRow({super.key, required this.session});

  final SessionSummary session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider(session.id)).value;
    if (s == null) return const SizedBox.shrink();
    final status = listStatusOf(s);
    final String until;
    if (status == TikumListStatus.ended) {
      until = timeRangeLabel(s.startTime, s.endTime);
    } else if (daysFromToday(s.startTime) > 0) {
      until = dayLabel(s.startTime);
    } else {
      until = 'to ${timeLabel(s.endTime)}';
    }
    return TikumSessionListRow(
      status: status,
      timeLabel: timeLabel(s.startTime),
      untilLabel: until,
      title: s.name,
      isHost: s.isHost,
      category: s.categoryLabel,
      locationLine: '${s.placeName} · ${s.area.district}',
      filled: s.takenCount,
      max: s.maxParticipants,
      reservedLabel: s.reservedSlots > 0 ? '${s.reservedSlots} reserved' : null,
      feeLabel: feeShort(s),
      note: listNoteOf(s),
      imagePath: s.coverImage,
      categoryColor: TikumColors.category(s.category.slug),
      onTap: () => context.push('/session/${s.id}'),
    );
  }
}

/// "Cancel friend request?" (Keep / Cancel request). Returns true to cancel.
Future<bool> confirmCancelFriendRequest(
  BuildContext context,
  String name,
) async {
  final result = await showTikumDialog<bool>(
    context,
    builder: (dialogContext) => TikumDialog(
      title: 'Cancel friend request?',
      body: "$name won't be notified.",
      cancelLabel: 'Keep',
      confirmLabel: 'Cancel request',
      onConfirm: () => Navigator.of(dialogContext).pop(true),
    ),
  );
  return result == true;
}

/// "Unfriend Raka?" (Cancel / Unfriend). Returns true to unfriend.
Future<bool> confirmUnfriend(BuildContext context, String name) async {
  final result = await showTikumDialog<bool>(
    context,
    builder: (dialogContext) => TikumDialog(
      title: 'Unfriend $name?',
      body:
          "You'll stop seeing each other's sessions and $name won't be "
          'notified.',
      confirmLabel: 'Unfriend',
      onConfirm: () => Navigator.of(dialogContext).pop(true),
    ),
  );
  return result == true;
}
