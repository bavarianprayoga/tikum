import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart' show sentAgoLabel;
import '../../core/models/models.dart' show Friendship;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/pull_to_refresh.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/illustration.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/profile_widgets.dart' show TikumAnswerButtons;
import '../../core/widgets/rows.dart';
import '../../core/widgets/skeleton.dart';
import '../../core/widgets/undo_toasts.dart';
import '../chats/chat_navigation.dart';
import '../participants/participant_avatars.dart';
import 'add_friends_screen.dart';
import 'friend_removals.dart';
import 'user_widgets.dart';

/// Friends ('/friends', Figma 2d), pushed over Profile from its friend
/// count, so Back returns to Profile: search, then [friendsListChildren],
/// the same list as the Social tab's Friends side.
class FriendsScreen extends ConsumerStatefulWidget {
  const FriendsScreen({super.key});

  @override
  ConsumerState<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends ConsumerState<FriendsScreen> with UndoToasts {
  String _query = '';

  /// The rows fade in on the first load only.
  final _reveal = FirstLoadReveal();

  @override
  Widget build(BuildContext context) {
    final count =
        ref.watch(meProvider).value?.friendsCount ??
        ref.watch(friendsListProvider).value?.length;
    return Scaffold(
      appBar: TikumPageHeader(
        title: 'Friends',
        subtitle: count == null
            ? null
            : '$count ${count == 1 ? 'friend' : 'friends'}',
        actionIcon: TikumIcons.userPlus,
        onAction: () => context.push('/friends/add'),
      ),
      // Pull to refresh (architecture.md § Data freshness).
      body: TikumPullToRefresh(
        onRefresh: () {
          ref
            ..invalidate(userSearchProvider)
            ..invalidate(friendRequestsProvider)
            ..invalidate(outgoingFriendRequestsProvider);
          return ref.refresh(friendsListProvider.future);
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: TikumInsets.page,
          children: [
            TikumSearchField(
              hint: 'Search by name or username',
              onChanged: (v) => setState(() => _query = v),
            ),
            ...friendsListChildren(
              context,
              ref,
              _query,
              reveal: _reveal,
              owner: this,
            ),
          ],
        ),
      ),
    );
  }
}

/// Pending friend requests with Decline / Accept, the requests I sent with
/// Cancel, then all friends with a chat button, all filtered by [query]
/// (name or @username). From 2 characters, [_people] adds everyone else who
/// matches; "All friends" then shows only when a friend matches. A row
/// opens the person's profile. The rows there by the time the friends
/// first load fade in top down ([reveal]); People's search results don't.
List<Widget> friendsListChildren(
  BuildContext context,
  WidgetRef ref,
  String query, {
  required FirstLoadReveal reveal,
  required UndoToasts owner,
}) {
  var index = 0;
  Widget fade(Widget child) =>
      FirstLoadFadeIn(index: index++, reveal: reveal, child: child);

  bool matches(String name, String username) {
    final q = query.trim().toLowerCase().replaceFirst('@', '');
    if (q.isEmpty) return true;
    return name.toLowerCase().contains(q) || username.toLowerCase().contains(q);
  }

  Future<bool> decline(Friendship r) =>
      ref.read(friendRemovalsProvider.notifier).remove(owner, r.id);

  Future<bool> accept(Friendship r) => runWithToast(
    context,
    () => ref.read(socialActionsProvider).acceptFriend(r.id),
    message: 'You and ${r.user.firstName} are now friends',
  );

  // DELETE /friends/{id} once "Cancel your friend request to $name?" is confirmed.
  Future<void> cancel(Friendship r) async {
    if (!await confirmCancelFriendRequest(context, r.user.firstName) ||
        !context.mounted) {
      return;
    }
    await runWithToast(
      context,
      () => ref.read(socialActionsProvider).declineOrRemoveFriend(r.id),
      message: 'Friend request cancelled',
    );
  }

  final friendsAsync = ref.watch(friendsListProvider);
  final requestsAsync = ref.watch(friendRequestsProvider);
  final removing = ref.watch(friendRemovalsProvider);
  final allRequests = requestsAsync.value ?? const <Friendship>[];
  final requests = [
    for (final r in allRequests)
      if (!removing.contains(r.id) && matches(r.user.name, r.user.username)) r,
  ];
  final allSent =
      ref.watch(outgoingFriendRequestsProvider).value ?? const <Friendship>[];
  final sent = [
    for (final r in allSent)
      if (matches(r.user.name, r.user.username)) r,
  ];
  final friends = friendsAsync.value;
  final shown = friends == null
      ? null
      : [
          for (final f in friends)
            if (!removing.contains(f.id) &&
                matches(f.user.name, f.user.username))
              f,
        ];
  if (shown != null) reveal.shown();
  // 2+ characters: also everyone else GET /users?q= finds.
  final searching = userSearchQuery(query) != null;

  final children = <Widget>[
    // Accept holds "Friends ✓". Decline folds immediately for Undo.
    // Built once the requests have loaded (so they don't grow in),
    // and anew per search, so filtering doesn't hold rows on screen.
    if (requestsAsync.value != null)
      TikumAnimatedColumn(
        key: ValueKey('friend-requests-${query.trim()}'),
        removeHold: allRequests.any((r) => removing.contains(r.id))
            ? Duration.zero
            : TikumAnswerButtons.confirmHold,
        children: [
          if (requests.isNotEmpty)
            fade(
              TikumSectionTitle(
                'Friend requests',
                badge: requests.length,
                key: const ValueKey('friend-requests-title'),
              ),
            ),
          for (final r in requests)
            fade(
              TappableRow(
                key: ValueKey('friend-request-${r.id}'),
                onTap: () => openUserProfile(
                  context,
                  r.user.id,
                  user: r.user,
                  heroTag: avatarHeroTag('requests', r.user.id),
                ),
                child: TikumUserRow(
                  initials: r.user.initials,
                  avatarColor: avatarColorFor(r.user.id),
                  photoUrl: r.user.photoUrl,
                  avatarHero: avatarHeroTag('requests', r.user.id),
                  name: r.user.name,
                  subtitle: '@${r.user.username}',
                  trailing: TikumAnswerButtons(
                    onDecline: () => decline(r),
                    onAccept: () => accept(r),
                  ),
                ),
              ),
            ),
        ],
      ),
    // GET /friends?status=outgoing: still waiting for the other person.
    if (sent.isNotEmpty) ...[
      fade(TikumSectionTitle('Sent requests', count: '${sent.length}')),
      for (final r in sent)
        fade(
          TappableRow(
            key: ValueKey('sent-request-${r.id}'),
            onTap: () => openUserProfile(
              context,
              r.user.id,
              user: r.user,
              heroTag: avatarHeroTag('sent', r.user.id),
            ),
            child: TikumUserRow(
              initials: r.user.initials,
              avatarColor: avatarColorFor(r.user.id),
              photoUrl: r.user.photoUrl,
              avatarHero: avatarHeroTag('sent', r.user.id),
              name: r.user.name,
              subtitle: '@${r.user.username} · ${sentAgoLabel(r.createdAt)}',
              trailing: RowButton(
                label: 'Cancel',
                variant: TikumButtonVariant.secondaryDestructive,
                maxWidth: 90,
                onPressed: () => cancel(r),
              ),
            ),
          ),
        ),
    ],
    // While searching, the section only shows when a friend matches.
    if (!searching || shown == null || shown.isNotEmpty)
      fade(const TikumSectionTitle('All friends')),
  ];

  Widget row(Friendship f) {
    final user = f.user;
    return TappableRow(
      key: ValueKey('friend-${user.id}'),
      onTap: () => openUserProfile(
        context,
        user.id,
        user: user,
        heroTag: avatarHeroTag('friends', user.id),
      ),
      child: TikumUserRow(
        initials: user.initials,
        avatarColor: avatarColorFor(user.id),
        photoUrl: user.photoUrl,
        avatarHero: avatarHeroTag('friends', user.id),
        name: user.name,
        subtitle: f.nextSessionLabel,
        trailing: TikumIconButton(
          icon: TikumIcons.chat,
          semanticLabel: 'Message ${user.firstName}',
          onPressed: () => openDirectChat(context, ref, user.id),
        ),
      ),
    );
  }

  children.addAll(
    handoffChildren(
      key: const ValueKey('all-friends'),
      skeleton: const TikumRowsSkeleton(TikumRowKind.person),
      fadeChild: false,
      children: shown == null
          ? (friendsAsync.hasError
                ? [
                    fade(
                      const TikumEmptyState(
                        icon: TikumIcons.alert,
                        title:
                            "Couldn't load your friends. Pull down to "
                            'try again.',
                      ),
                    ),
                  ]
                : null)
          : [
              if (shown.isEmpty && !searching)
                fade(
                  TikumEmptyState(
                    icon: TikumIcons.users,
                    illustration: query.trim().isEmpty
                        ? TikumIllustration.friends
                        : null,
                    title: query.trim().isEmpty
                        ? 'No friends yet'
                        : 'No friends match "${query.trim()}"',
                  ),
                ),
              for (final f in shown) fade(row(f)),
            ],
    ),
  );
  if (searching) {
    children.addAll(
      _people(
        ref,
        query.trim(),
        pendingIds: {
          for (final r in [...allRequests, ...allSent]) r.user.id,
        },
        foundAny:
            requests.isNotEmpty ||
            sent.isNotEmpty ||
            (shown?.isNotEmpty ?? false),
      ),
    );
  }
  return children;
}

/// People: what GET /users?q= finds besides friends and people whose
/// request is already under Friend requests or Sent requests
/// ([pendingIds]), each with Add / Accept ([PersonRow]).
List<Widget> _people(
  WidgetRef ref,
  String query, {
  required Set<String> pendingIds,
  required bool foundAny,
}) {
  final async = ref.watch(userSearchProvider(query));
  final people = async.value;
  final others = people == null
      ? null
      : [
          for (final e in people)
            if (!e.isFriend && !pendingIds.contains(e.id)) e,
        ];
  return [
    const TikumSectionTitle('People'),
    ...handoffChildren(
      key: const ValueKey('people'),
      skeleton: const TikumRowsSkeleton(TikumRowKind.person, count: 4),
      children: others == null
          ? (async.hasError
                ? const [
                    TikumEmptyState(
                      icon: TikumIcons.alert,
                      title:
                          "Couldn't load people. Pull down to try "
                          'again.',
                    ),
                  ]
                : null)
          : others.isEmpty
          ? [
              TikumEmptyState(
                icon: TikumIcons.users,
                title: foundAny
                    ? 'No one else matches "$query"'
                    : 'No one matches "$query"',
              ),
            ]
          : [for (final e in others) PersonRow(e)],
    ),
  ];
}
