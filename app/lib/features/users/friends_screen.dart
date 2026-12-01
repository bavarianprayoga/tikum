import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart' show FriendRequest;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/rows.dart';
import '../chats/chat_navigation.dart';
import '../participants/participant_avatars.dart';
import 'user_widgets.dart';

/// Friends ('/friends', Figma 2d): search, pending friend requests with
/// Decline / Accept, and all friends with a chat button. A row opens the
/// person's profile.
class FriendsScreen extends ConsumerStatefulWidget {
  const FriendsScreen({super.key});

  @override
  ConsumerState<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends ConsumerState<FriendsScreen> {
  String _query = '';

  bool _matches(String name, String username) {
    final q = _query.trim().toLowerCase().replaceFirst('@', '');
    if (q.isEmpty) return true;
    return name.toLowerCase().contains(q) || username.toLowerCase().contains(q);
  }

  void _decline(FriendRequest r) {
    final social = ref.read(socialActionsProvider);
    Map<String, Object?>? row;
    runWithToast(
      context,
      () async => row = await social.declineOrRemoveFriend(r.id),
      message: 'Friend request declined',
      actionLabel: 'Undo',
      onAction: () {
        final deleted = row;
        if (deleted != null) {
          social.restoreFriendship(deleted).catchError((Object _) {});
        }
      },
    );
  }

  void _accept(FriendRequest r) {
    runWithToast(
      context,
      () => ref.read(socialActionsProvider).acceptFriend(r.id),
      message: 'You and ${r.user.firstName} are now friends',
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider).value;
    final friendsAsync = ref.watch(friendsListProvider);
    final requests = [
      for (final r in ref.watch(friendRequestsProvider).value ?? const [])
        if (_matches(r.user.name, r.user.username)) r,
    ];
    final friends = friendsAsync.value;

    final children = <Widget>[
      TikumSearchField(
        hint: 'Search friends',
        onChanged: (v) => setState(() => _query = v),
      ),
      if (requests.isNotEmpty) ...[
        const SizedBox(height: 20),
        TikumSectionTitle('Friend requests · ${requests.length}'),
        const SizedBox(height: 4),
        for (final r in requests)
          TappableRow(
            key: ValueKey('friend-request-${r.id}'),
            onTap: () => openUserProfile(context, r.user.id),
            child: TikumUserRow(
              initials: r.user.initials,
              avatarColor: avatarColorFor(r.user.id),
              name: r.user.name,
              subtitle: r.subtitle,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  RowButton(
                    label: 'Decline',
                    maxWidth: 90,
                    onPressed: () => _decline(r),
                  ),
                  RowButton(
                    label: 'Accept',
                    variant: TikumButtonVariant.primary,
                    maxWidth: 90,
                    onPressed: () => _accept(r),
                  ),
                ],
              ),
            ),
          ),
      ],
      const SizedBox(height: 20),
      const TikumSectionTitle('All friends'),
      const SizedBox(height: 4),
    ];

    if (friends == null) {
      children.add(
        friendsAsync.hasError
            ? const TikumEmptyState(
                icon: TikumIcons.alert,
                title: "Couldn't load your friends",
              )
            : const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(
                  child: CircularProgressIndicator(color: TikumColors.accent),
                ),
              ),
      );
    } else {
      final shown = [
        for (final f in friends)
          if (_matches(f.user.name, f.user.username)) f,
      ];
      if (shown.isEmpty) {
        children.add(
          TikumEmptyState(
            icon: TikumIcons.users,
            title: _query.trim().isEmpty
                ? 'No friends yet'
                : 'No friends match "${_query.trim()}"',
          ),
        );
      }
      for (final f in shown) {
        children.add(
          TappableRow(
            key: ValueKey('friend-${f.id}'),
            onTap: () => openUserProfile(context, f.id),
            child: TikumUserRow(
              initials: f.user.initials,
              avatarColor: avatarColorFor(f.id),
              name: f.user.name,
              subtitle: f.nextSessionLabel,
              trailing: TikumIconButton(
                icon: TikumIcons.chat,
                semanticLabel: 'Message ${f.user.firstName}',
                onPressed: () => openDirectChat(context, ref, f.id),
              ),
            ),
          ),
        );
      }
    }

    final count = me?.friendsCount ?? friends?.length;
    return Scaffold(
      appBar: TikumPageHeader(
        title: 'Friends',
        subtitle: count == null ? null : '$count friends',
        actionIcon: TikumIcons.userPlus,
        onAction: () => context.push('/friends/add'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: children,
      ),
    );
  }
}
