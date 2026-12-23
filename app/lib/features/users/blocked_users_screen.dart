import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart' show BlockedUser;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/rows.dart';
import '../../core/widgets/skeleton.dart';
import '../participants/participant_avatars.dart';
import 'user_widgets.dart';

/// Blocked users ('/settings/blocked', Figma 2g): "Unblock" removes the
/// row. There is no Undo: what the block removed doesn't come back
/// (social.md § DELETE /blocks), so blocking again is a new block.
class BlockedUsersScreen extends ConsumerWidget {
  const BlockedUsersScreen({super.key});

  Future<bool> _unblock(BuildContext context, WidgetRef ref, BlockedUser b) {
    return runWithToast(
      context,
      () => ref.read(socialActionsProvider).unblock(b.userId),
      key: ('unblock', b.userId),
      message: '${b.user.firstName} unblocked',
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(blockedUsersProvider);
    final blocked = async.value;

    final List<Widget>? children;
    if (blocked == null) {
      children = async.hasError
          ? [
              TikumLoadError(
                title: "Couldn't load blocked users",
                onRetry: () => ref.invalidate(blockedUsersProvider),
                retrying: async.isLoading,
                centered: false,
              ),
            ]
          : null;
    } else {
      children = [
        // An unblocked row folds away and the rows below close the gap.
        TikumAnimatedColumn(
          key: const ValueKey('blocked-list'),
          children: [
            if (blocked.isNotEmpty)
              TikumSectionTitle(
                '${blocked.length} blocked',
                key: const ValueKey('blocked-list-title'),
              ),
            for (final b in blocked)
              _BlockedRow(
                key: ValueKey('blocked-${b.userId}'),
                blocked: b,
                onUnblock: () => _unblock(context, ref, b),
              ),
          ],
        ),
        if (blocked.isEmpty)
          const TikumEmptyState(
            icon: TikumIcons.ban,
            title: "You haven't blocked anyone",
            body: 'People you block show up here',
          ),
      ];
    }

    return Scaffold(
      appBar: const TikumPageHeader(title: 'Blocked people'),
      body: ListView(
        padding: TikumInsets.page.copyWith(top: 0),
        children: handoffChildren(
          skeleton: const TikumRowsSkeleton(TikumRowKind.person, count: 4),
          children: children,
        ),
      ),
    );
  }
}

/// A blocked person with Unblock, which shows a spinner while it runs.
class _BlockedRow extends StatefulWidget {
  const _BlockedRow({
    super.key,
    required this.blocked,
    required this.onUnblock,
  });

  final BlockedUser blocked;
  final Future<bool> Function() onUnblock;

  @override
  State<_BlockedRow> createState() => _BlockedRowState();
}

class _BlockedRowState extends State<_BlockedRow> {
  bool _busy = false;

  Future<void> _unblock() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.onUnblock();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.blocked;
    return TikumUserRow(
      initials: b.user.initials,
      avatarColor: avatarColorFor(b.userId),
      photoUrl: b.user.photoUrl,
      name: b.user.name,
      subtitle: b.blockedOnText,
      trailing: RowButton(label: 'Unblock', busy: _busy, onPressed: _unblock),
    );
  }
}
