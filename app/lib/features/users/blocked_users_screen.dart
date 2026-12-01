import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart' show BlockedUser;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/rows.dart';
import '../participants/participant_avatars.dart';
import 'user_widgets.dart';

/// Blocked users ('/settings/blocked', Figma 2g): "Unblock" removes the
/// row and offers Undo.
class BlockedUsersScreen extends ConsumerWidget {
  const BlockedUsersScreen({super.key});

  void _unblock(BuildContext context, WidgetRef ref, BlockedUser b) {
    final social = ref.read(socialActionsProvider);
    BlockedUser? removed;
    runWithToast(
      context,
      () async => removed = await social.unblock(b.userId),
      message: '${b.user.firstName} unblocked',
      actionLabel: 'Undo',
      onAction: () {
        social.restoreBlock(removed ?? b).catchError((Object _) {});
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(blockedUsersProvider);
    final blocked = async.value;

    final List<Widget> children;
    if (blocked == null) {
      children = [
        if (async.hasError)
          const TikumEmptyState(
            icon: TikumIcons.alert,
            title: "Couldn't load blocked users",
          )
        else
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: CircularProgressIndicator(color: TikumColors.accent),
            ),
          ),
      ];
    } else if (blocked.isEmpty) {
      children = const [
        TikumEmptyState(
          icon: TikumIcons.ban,
          title: 'No blocked users',
          body: 'People you block show up here.',
        ),
      ];
    } else {
      children = [
        TikumSectionTitle('${blocked.length} blocked'),
        const SizedBox(height: 4),
        for (final b in blocked)
          TikumUserRow(
            key: ValueKey('blocked-${b.userId}'),
            initials: b.user.initials,
            avatarColor: avatarColorFor(b.userId),
            name: b.user.name,
            subtitle: b.blockedOnText,
            trailing: RowButton(
              label: 'Unblock',
              onPressed: () => _unblock(context, ref, b),
            ),
          ),
      ];
    }

    return Scaffold(
      appBar: const TikumPageHeader(title: 'Blocked users'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: children,
      ),
    );
  }
}
