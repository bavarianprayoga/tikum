import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart' show mutualFriendsLabel;
import '../../core/models/models.dart' show UserListEntry;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/pull_to_refresh.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/rows.dart';
import '../../core/widgets/skeleton.dart';
import '../participants/participant_avatars.dart';
import 'user_widgets.dart';

/// Someone's friends ('/user/:id/friends'), opened from the friends count
/// on their profile when their `friends_visibility` lets me
/// ([UserProfile.canSeeFriends]): GET /users/{id}/friends, me first, then
/// my friends, then the others, each by name. A row opens that profile.
class UserFriendsScreen extends ConsumerStatefulWidget {
  const UserFriendsScreen({super.key, required this.userId});

  final String userId;

  @override
  ConsumerState<UserFriendsScreen> createState() => _UserFriendsScreenState();
}

class _UserFriendsScreenState extends ConsumerState<UserFriendsScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(userProfileProvider(widget.userId)).value;
    final name = profile?.firstName;
    final count = profile?.friendsCount;
    final friends = ref.watch(userFriendsProvider(widget.userId));
    return Scaffold(
      appBar: TikumPageHeader(
        title: name == null ? 'Friends' : "$name's friends",
        subtitle: count == null
            ? null
            : '$count ${count == 1 ? 'friend' : 'friends'}',
      ),
      // Pull to refresh (architecture.md § Data freshness).
      body: TikumPullToRefresh(
        hasContent: friends.hasValue && !_isPrivate(friends),
        onRefresh: () => ref.refresh(userFriendsProvider(widget.userId).future),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: TikumInsets.page,
          children: [
            TikumSearchField(
              hint: name == null ? 'Search friends' : "Search $name's friends",
              onChanged: (q) => setState(() => _query = q),
            ),
            const SizedBox(height: TikumSpace.sm),
            ...handoffChildren(
              skeleton: const TikumRowsSkeleton(TikumRowKind.person),
              children: _rows(friends),
            ),
          ],
        ),
      ),
    );
  }

  /// Also with the old list, which a failed refresh keeps in `value`.
  static bool _isPrivate(AsyncValue<Object?> friends) =>
      switch (friends.error) {
        TikumApiException(code: 'FRIENDS_HIDDEN') => true,
        _ => false,
      };

  /// Null while the friends load.
  List<Widget>? _rows(AsyncValue<List<UserListEntry>> async) {
    if (_isPrivate(async)) {
      return const [
        TikumEmptyState(
          icon: TikumIcons.lock,
          title: 'This friends list is private',
        ),
      ];
    }
    final friends = async.value;
    if (friends == null) {
      if (!async.hasError) return null;
      return [
        TikumLoadError(
          title: "Couldn't load friends. Pull down to try again.",
          onRetry: () => ref.invalidate(userFriendsProvider(widget.userId)),
          retrying: async.isLoading,
          centered: false,
        ),
      ];
    }

    final q = _query.trim().toLowerCase().replaceFirst('@', '');
    final shown = [
      for (final f in friends)
        if (q.isEmpty ||
            f.user.name.toLowerCase().contains(q) ||
            f.user.username.toLowerCase().contains(q))
          f,
    ];
    if (shown.isEmpty) {
      return [
        TikumEmptyState(
          icon: TikumIcons.users,
          title: q.isEmpty
              ? 'No friends to show'
              : 'No friends match "${_query.trim()}"',
        ),
      ];
    }
    final meId = ref.watch(meProvider).value?.id;
    final chevron = context.colors.inkSubtle;
    return [
      for (final f in shown)
        TappableRow(
          key: ValueKey('user-friend-${f.id}'),
          onTap: () => openUserProfile(
            context,
            f.id,
            user: f.user,
            heroTag: avatarHeroTag(widget.userId, f.id),
          ),
          child: TikumUserRow(
            initials: f.user.initials,
            avatarColor: avatarColorFor(f.id),
            photoUrl: f.user.photoUrl,
            avatarHero: avatarHeroTag(widget.userId, f.id),
            name: f.user.name,
            subtitle: _subtitle(f, meId),
            trailing: TikumIcon(
              TikumIcons.chevronRight,
              size: 18,
              color: chevron,
            ),
          ),
        ),
    ];
  }

  /// "You", "@raka · your friend", "@dita.w · 2 mutual friends" or "@dita.w".
  String _subtitle(UserListEntry f, String? meId) {
    final handle = '@${f.user.username}';
    if (f.id == meId) return 'You';
    if (f.isFriend) return '$handle · your friend';
    final mutual = mutualFriendsLabel(f.mutualFriendsCount);
    return mutual == null ? handle : '$handle · $mutual';
  }
}
