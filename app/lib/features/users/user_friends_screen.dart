import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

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
/// on their profile: GET /users/{id}/friends, me first, then my friends,
/// then the others, each by name, or that the list is private when their
/// `friends_visibility` shuts me out. A row opens that profile.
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
    final friends = ref.watch(userFriendsProvider(widget.userId));
    return Scaffold(
      appBar: TikumPageHeader(title: 'Friends', subtitle: profile?.name),
      // Pull to refresh (architecture.md § Data freshness).
      body: TikumPullToRefresh(
        hasContent: friends.hasValue && !_isPrivate(friends),
        onRefresh: () => ref.refresh(userFriendsProvider(widget.userId).future),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: TikumInsets.page,
          children: [
            TikumSearchField(
              hint: 'Search by name or username',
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
            subtitle: f.subtitle,
            trailing: TikumIcon(
              TikumIcons.chevronRight,
              size: 18,
              color: chevron,
            ),
          ),
        ),
    ];
  }
}
