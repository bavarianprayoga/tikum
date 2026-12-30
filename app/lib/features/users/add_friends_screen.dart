import 'dart:async' show Timer;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart' show UserListEntry;
import '../../core/motion.dart';
import '../../core/pending.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/rows.dart';
import '../../core/widgets/skeleton.dart';
import '../participants/participant_avatars.dart';
import 'user_widgets.dart';

/// A people search runs this long after the last keystroke.
const peopleSearchWait = Duration(milliseconds: 300);

/// Add friends ('/friends/add', Figma 2j): search everyone by name or
/// username, or pick from "People from your sessions". "Add" sends a
/// request and turns into "Requested".
class AddFriendsScreen extends ConsumerStatefulWidget {
  const AddFriendsScreen({super.key});

  @override
  ConsumerState<AddFriendsScreen> createState() => _AddFriendsScreenState();
}

class _AddFriendsScreenState extends ConsumerState<AddFriendsScreen> {
  /// The text searched for: the field's text once typing pauses.
  String _query = '';
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _onChanged(String text) {
    _timer?.cancel();
    if (text.trim().isEmpty) {
      // Back to the suggestions at once; the next search starts fresh.
      setState(() => _query = '');
      return;
    }
    _timer = Timer(peopleSearchWait, () {
      if (mounted) setState(() => _query = text);
    });
  }

  List<Widget> _suggestions() {
    final async = ref.watch(friendSuggestionsProvider);
    final people = async.value;
    return handoffChildren(
      skeleton: const TikumRowsSkeleton(TikumRowKind.person),
      children: people == null
          ? (async.hasError
                ? [
                    _PeopleError(
                      onRetry: () => ref.invalidate(friendSuggestionsProvider),
                      retrying: async.isLoading,
                    ),
                  ]
                : null)
          : people.isEmpty
          ? const [
              TikumEmptyState(
                icon: TikumIcons.users,
                title: 'No suggestions right now',
              ),
            ]
          : [
              for (final e in people)
                PersonRow(e, list: friendSuggestionsProvider),
            ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.trim();
    final searching = query.isNotEmpty;

    return Scaffold(
      appBar: const TikumPageHeader(title: 'Add friends'),
      body: ListView(
        padding: TikumInsets.page,
        children: [
          TikumSearchField(
            hint: 'Search by name or username',
            onChanged: _onChanged,
          ),
          if (searching) ...[
            const SizedBox(height: TikumSpace.lg),
            PeopleResults(query: query),
          ] else ...[
            const TikumSectionTitle('People from your sessions'),
            ..._suggestions(),
          ],
        ],
      ),
    );
  }
}

/// The people a search for [query] finds, after a 2 px slot for the loading
/// bar, on Add friends and in the Friends search. While a new query loads,
/// the previous results stay at 50% under the bar, then crossfade to the new
/// ones. A null [query] is a search still to come: the skeleton shows.
class PeopleResults extends ConsumerStatefulWidget {
  const PeopleResults({
    super.key,
    required this.query,
    this.skeletonRows = 7,
    this.where,
    this.foundElsewhere = false,
  });

  final String? query;
  final int skeletonRows;

  /// The people to show of those found; all without it.
  final bool Function(UserListEntry person)? where;

  /// Other lists on the page have a match, so none here is "no one else".
  final bool foundElsewhere;

  @override
  ConsumerState<PeopleResults> createState() => _PeopleResultsState();
}

class _PeopleResultsState extends ConsumerState<PeopleResults> {
  /// The last results on screen. While a newer query loads they stay
  /// visible, dimmed, instead of a skeleton.
  ({String query, List<UserListEntry> people})? _shown;

  @override
  Widget build(BuildContext context) {
    final query = widget.query;
    final async = query == null ? null : ref.watch(userSearchProvider(query));
    final people = async?.value;
    if (people != null) {
      _shown = (query: query!, people: people);
    } else if (async != null && !async.isLoading) {
      _shown = null;
    }
    final shown = _shown;
    final stale = shown != null && shown.query != query;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 2,
          child: stale
              ? LinearProgressIndicator(
                  minHeight: 2,
                  color: context.colors.accent,
                  backgroundColor: Colors.transparent,
                )
              : null,
        ),
        TikumHandoff(
          skeleton: TikumRowsSkeleton(
            TikumRowKind.person,
            count: widget.skeletonRows,
          ),
          child: shown != null
              ? _found(shown, stale: stale)
              : async != null && async.hasError
              ? _PeopleError(
                  onRetry: () => ref.invalidate(userSearchProvider(query!)),
                  retrying: async.isLoading,
                )
              : null,
        ),
      ],
    );
  }

  Widget _found(
    ({String query, List<UserListEntry> people}) shown, {
    required bool stale,
  }) {
    final fade = TikumMotion.fadeOf(context, TikumMotion.short);
    final where = widget.where;
    final people = where == null ? shown.people : shown.people.where(where);
    return AnimatedOpacity(
      key: const ValueKey('search-results'),
      opacity: stale ? 0.5 : 1,
      duration: fade,
      curve: TikumMotion.standard,
      child: AnimatedSwitcher(
        duration: fade,
        reverseDuration: TikumMotion.exitOf(context, TikumMotion.short),
        switchInCurve: TikumMotion.standard,
        switchOutCurve: TikumMotion.standard,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topCenter,
          children: [...previous, ?current],
        ),
        child: Column(
          key: ValueKey(shown.query),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: people.isEmpty
              ? [
                  TikumEmptyState(
                    icon: TikumIcons.users,
                    title: widget.foundElsewhere
                        ? 'No one else matches "${shown.query}"'
                        : 'No one matches "${shown.query}"',
                  ),
                ]
              : [
                  for (final e in people)
                    PersonRow(e, list: userSearchProvider(shown.query)),
                ],
        ),
      ),
    );
  }
}

class _PeopleError extends StatelessWidget {
  const _PeopleError({required this.onRetry, required this.retrying});

  final VoidCallback onRetry;
  final bool retrying;

  @override
  Widget build(BuildContext context) => TikumLoadError(
    title: "Couldn't load people",
    onRetry: onRetry,
    retrying: retrying,
    centered: false,
  );
}

/// A person from GET /users or GET /users/suggestions, on Add friends and
/// in the Friends search, with the [FriendButton]. A tap opens the profile.
class PersonRow extends StatelessWidget {
  PersonRow(this.entry, {required this.list})
    : super(key: ValueKey('person-${entry.id}'));

  final UserListEntry entry;

  /// The list with this row.
  final Loaded list;

  @override
  Widget build(BuildContext context) {
    final user = entry.user;
    return TappableRow(
      onTap: () => openUserProfile(
        context,
        user.id,
        user: user,
        heroTag: avatarHeroTag('people', user.id),
      ),
      child: TikumUserRow(
        initials: user.initials,
        avatarColor: avatarColorFor(user.id),
        photoUrl: user.photoUrl,
        avatarHero: avatarHeroTag('people', user.id),
        name: user.name,
        subtitle: entry.subtitle,
        subtitleLines: 2,
        trailing: FriendButton(
          user,
          friendshipId: entry.friendshipId,
          list: list,
        ),
      ),
    );
  }
}
