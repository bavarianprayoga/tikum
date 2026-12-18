import 'dart:async' show Timer;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/haptics.dart';
import '../../core/models/models.dart' show Friendship, UserListEntry;
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/rows.dart';
import '../../core/widgets/skeleton.dart';
import '../participants/participant_avatars.dart';
import 'friend_removals.dart';
import 'user_widgets.dart';

/// Add friends ('/friends/add', Figma 2j): search everyone by name or
/// username, or pick from "People from your sessions". "Add" sends a
/// request and turns into "Requested".
class AddFriendsScreen extends ConsumerStatefulWidget {
  const AddFriendsScreen({super.key});

  @override
  ConsumerState<AddFriendsScreen> createState() => _AddFriendsScreenState();
}

class _AddFriendsScreenState extends ConsumerState<AddFriendsScreen> {
  /// The search runs this long after the last keystroke.
  static const _debounce = Duration(milliseconds: 300);

  /// The text searched for: the field's text once typing pauses.
  String _query = '';
  Timer? _timer;

  /// The last search results on screen. While a newer query loads they stay
  /// visible, dimmed, instead of a spinner.
  ({String query, List<UserListEntry> people})? _shown;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _onChanged(String text) {
    _timer?.cancel();
    if (text.trim().isEmpty) {
      // Back to the suggestions at once; the next search starts fresh.
      setState(() {
        _query = '';
        _shown = null;
      });
      return;
    }
    _timer = Timer(_debounce, () {
      if (mounted) setState(() => _query = text);
    });
  }

  List<Widget> _list(
    AsyncValue<List<UserListEntry>> async, {
    required String emptyTitle,
  }) {
    final people = async.value;
    return handoffChildren(
      skeleton: const TikumRowsSkeleton(TikumRowKind.person),
      children: people == null
          ? (async.hasError ? const [_peopleError] : null)
          : people.isEmpty
          ? [TikumEmptyState(icon: TikumIcons.users, title: emptyTitle)]
          : [for (final e in people) PersonRow(e)],
    );
  }

  static const _peopleError = TikumEmptyState(
    icon: TikumIcons.alert,
    title: "Couldn't load people",
  );

  /// The results for [query], after a 2 px slot for the loading bar. While
  /// a new query loads, the previous results stay at 50% under the bar,
  /// then crossfade to the new ones.
  List<Widget> _results(String query) {
    final async = ref.watch(userSearchProvider(query));
    final people = async.value;
    if (people != null) {
      _shown = (query: query, people: people);
    } else if (!async.isLoading) {
      _shown = null;
    }
    final shown = _shown;
    final stale = shown != null && shown.query != query;
    return [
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
        key: const ValueKey('search'),
        skeleton: const TikumRowsSkeleton(TikumRowKind.person),
        child: shown == null
            ? (async.hasError ? _peopleError : null)
            : _found(shown, stale: stale),
      ),
    ];
  }

  Widget _found(
    ({String query, List<UserListEntry> people}) shown, {
    required bool stale,
  }) {
    final fade = TikumMotion.fadeOf(context, TikumMotion.short);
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
          children: shown.people.isEmpty
              ? [
                  TikumEmptyState(
                    icon: TikumIcons.users,
                    title: 'No one matches "${shown.query}"',
                  ),
                ]
              : [for (final e in shown.people) PersonRow(e)],
        ),
      ),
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
            ..._results(query),
          ] else ...[
            const TikumSectionTitle('People from your sessions'),
            ..._list(
              ref.watch(friendSuggestionsProvider),
              emptyTitle: 'No suggestions right now',
            ),
          ],
        ],
      ),
    );
  }
}

/// A person from GET /users or GET /users/suggestions, on Add friends and
/// in the Friends search: Add, Requested (tap to cancel), Accept, or a
/// disabled Friends. A tap opens the profile. "Add" turns into "Requested"
/// at once, before the API answers, and back to "Add" if it fails. It is one
/// button throughout, morphing in place from one answer to the next.
class PersonRow extends ConsumerStatefulWidget {
  PersonRow(this.entry) : super(key: ValueKey('person-${entry.id}'));

  final UserListEntry entry;

  @override
  ConsumerState<PersonRow> createState() => _PersonRowState();
}

class _PersonRowState extends ConsumerState<PersonRow> {
  /// "Add" was tapped and the outgoing requests don't show it yet: the row
  /// says "Requested" and ignores taps.
  bool _requested = false;

  /// Our pending request with the person, from GET /friends?status=outgoing
  /// and ?status=incoming (search results only carry `is_friend`).
  Friendship? _pending() {
    for (final f in [
      ...?ref.watch(outgoingFriendRequestsProvider).value,
      ...?ref.watch(friendRequestsProvider).value,
    ]) {
      if (f.user.id == widget.entry.id) return f;
    }
    return null;
  }

  Future<void> _onButton(Friendship? pending) async {
    final social = ref.read(socialActionsProvider);
    final name = widget.entry.user.firstName;
    if (pending != null && pending.isOutgoing) {
      if (!await confirmCancelFriendRequest(context, name) || !mounted) {
        return;
      }
      final cancelled = await runWithToast(
        context,
        () => social.declineOrRemoveFriend(pending.id),
        message: 'Friend request cancelled',
      );
      if (cancelled && mounted) setState(() => _requested = false);
      return;
    }
    if (pending != null) {
      final accepted = await runWithToast(
        context,
        () => social.acceptFriend(pending.id),
        message: 'You and $name are now friends',
      );
      if (accepted) TikumHaptics.success();
      return;
    }
    if (_requested) return;
    setState(() => _requested = true);
    final sent = await runWithToast(
      context,
      () => social.sendFriendRequest(widget.entry.id),
      message: 'Friend request sent',
    );
    if (!sent && mounted) setState(() => _requested = false);
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final pending = e.isFriend ? null : _pending();
    final removing = ref.watch(friendRemovalsProvider).contains(pending?.id);
    // The outgoing requests now hold ours: they take over.
    if (pending != null) _requested = false;
    final String label;
    final VoidCallback? onPressed;
    if (e.isFriend) {
      label = 'Friends';
      onPressed = null;
    } else if (removing) {
      label = 'Add';
      onPressed = null;
    } else if (_requested) {
      // Not disabled, so the button doesn't dim while the request is sent.
      label = 'Requested';
      onPressed = () {};
    } else if (pending != null && pending.isOutgoing) {
      label = 'Requested';
      onPressed = () => _onButton(pending);
    } else {
      label = pending != null ? 'Accept' : 'Add';
      onPressed = () => _onButton(pending);
    }
    return TappableRow(
      onTap: () => openUserProfile(
        context,
        e.id,
        user: e.user,
        heroTag: avatarHeroTag('people', e.id),
      ),
      child: TikumUserRow(
        initials: e.user.initials,
        avatarColor: avatarColorFor(e.id),
        photoUrl: e.user.photoUrl,
        avatarHero: avatarHeroTag('people', e.id),
        name: e.user.name,
        subtitle: e.subtitle,
        trailing: RowButton(
          label: label,
          variant: pending?.isOutgoing == true
              ? TikumButtonVariant.secondaryDestructive
              : TikumButtonVariant.secondary,
          onPressed: onPressed,
        ),
      ),
    );
  }
}
