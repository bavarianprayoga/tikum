import 'dart:async' show Timer;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart' show sentAgoLabel;
import '../../core/models/models.dart' show Friendship;
import '../../core/pending.dart';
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
        actionLabel: 'Add friends',
        onAction: () => context.push('/friends/add'),
      ),
      // Pull to refresh (architecture.md § Data freshness).
      body: TikumPullToRefresh(
        hasContent: ref.watch(friendsListProvider).hasValue,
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
/// (name or @username). From 2 characters, [_People] adds everyone else who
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

  Future<bool> decline(Friendship r) => declineFriendRequest(ref, owner, r.id);

  Future<bool> accept(Friendship r) => runWithToast(
    context,
    () => ref.read(socialActionsProvider).acceptFriend(r.id),
    key: ('friendship', r.user.id),
    message: 'You and ${r.user.firstName} are now friends',
  );

  // Ends my request once "Cancel your friend request to $name?" is confirmed.
  Future<void> cancel(Friendship r) async {
    if (!await confirmCancelFriendRequest(context, r.user.firstName) ||
        !context.mounted) {
      return;
    }
    final social = ref.read(socialActionsProvider);
    await ref
        .read(removedProvider.notifier)
        .remove(
          r.id,
          () => runWithToast(
            context,
            () => social.endFriendRequest(r.id),
            key: ('friendship', r.user.id),
            message: 'Friend request cancelled',
          ),
        );
  }

  final friendsAsync = ref.watch(friendsListProvider);
  final requestsAsync = ref.watch(friendRequestsProvider);
  final removed = ref.watch(removedProvider);
  final allRequests = requestsAsync.value ?? const <Friendship>[];
  final requests = [
    for (final r in allRequests)
      if (!removed.contains(r.id) && matches(r.user.name, r.user.username)) r,
  ];
  final allSent =
      ref.watch(outgoingFriendRequestsProvider).value ?? const <Friendship>[];
  final sent = [
    for (final r in allSent)
      if (!removed.contains(r.id) && matches(r.user.name, r.user.username)) r,
  ];
  final friends = friendsAsync.value;
  final shown = friends == null
      ? null
      : [
          for (final f in friends)
            if (!removed.contains(f.id) &&
                matches(f.user.name, f.user.username))
              f,
        ];
  if (shown != null) reveal.shown();
  // 2+ characters: also everyone else GET /users?q= finds.
  final searching = userSearchQuery(query) != null;

  final children = <Widget>[
    // Accept holds "Friends ✓". Decline folds immediately for Undo.
    // Built once the requests have loaded (so they don't grow in).
    if (requestsAsync.value != null)
      TikumAnimatedColumn(
        key: const ValueKey('friend-requests'),
        filter: query.trim(),
        removeHold: allRequests.any((r) => removed.contains(r.id))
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
                      TikumLoadError(
                        title:
                            "Couldn't load your friends. Pull down to "
                            'try again.',
                        onRetry: () =>
                            friendListProviders.forEach(ref.invalidate),
                        retrying: friendsAsync.isLoading,
                        centered: false,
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
    children.addAll([
      const TikumSectionTitle('People'),
      _People(
        key: const ValueKey('people'),
        query: query.trim(),
        pendingIds: {
          for (final r in [...allRequests, ...allSent]) r.user.id,
        },
        foundAny:
            requests.isNotEmpty ||
            sent.isNotEmpty ||
            (shown?.isNotEmpty ?? false),
      ),
    ]);
  }
  return children;
}

/// People: what GET /users?q= finds besides friends and people whose
/// request is already under Friend requests or Sent requests
/// ([pendingIds]), each with Add / Accept ([PersonRow]). It searches once
/// typing pauses, as Add friends does; the lists above filter at once.
class _People extends ConsumerStatefulWidget {
  const _People({
    super.key,
    required this.query,
    required this.pendingIds,
    required this.foundAny,
  });

  final String query;
  final Set<String> pendingIds;

  /// Whether the lists above have a match.
  final bool foundAny;

  @override
  ConsumerState<_People> createState() => _PeopleState();
}

class _PeopleState extends ConsumerState<_People> {
  /// The text searched for; null until typing first pauses. Scrolled back
  /// into view, an earlier search shows at once.
  late String? _query = ref.read(userSearchProvider(widget.query).exists)
      ? widget.query
      : null;
  Timer? _timer;

  void _wait() {
    _timer?.cancel();
    _timer = Timer(peopleSearchWait, () {
      if (mounted) setState(() => _query = widget.query);
    });
  }

  @override
  void initState() {
    super.initState();
    if (_query == null) _wait();
  }

  @override
  void didUpdateWidget(_People oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != oldWidget.query) _wait();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PeopleResults(
    query: _query,
    skeletonRows: 4,
    where: (e) => !e.isFriend && !widget.pendingIds.contains(e.id),
    foundElsewhere: widget.foundAny,
  );
}
