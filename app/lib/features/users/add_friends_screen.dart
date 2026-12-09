import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart' show Friendship, UserListEntry;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/rows.dart';
import '../participants/participant_avatars.dart';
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
  String _query = '';

  List<Widget> _list(
    AsyncValue<List<UserListEntry>> async, {
    required String emptyTitle,
  }) {
    final people = async.value;
    if (people == null) {
      return [
        if (async.hasError)
          const TikumEmptyState(
            icon: TikumIcons.alert,
            title: "Couldn't load people",
          )
        else
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: CircularProgressIndicator(color: TikumColors.accent),
            ),
          ),
      ];
    }
    if (people.isEmpty) {
      return [TikumEmptyState(icon: TikumIcons.users, title: emptyTitle)];
    }
    return [for (final e in people) PersonRow(e)];
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.trim();
    final searching = query.isNotEmpty;

    return Scaffold(
      appBar: const TikumPageHeader(title: 'Add friends'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          TikumSearchField(
            hint: 'Search by name or username',
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: 20),
          if (searching)
            ..._list(
              ref.watch(userSearchProvider(query)),
              emptyTitle: 'No one matches "$query"',
            )
          else ...[
            const TikumSectionTitle('People from your sessions'),
            const SizedBox(height: 4),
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
/// disabled Friends. A tap opens the profile.
class PersonRow extends ConsumerWidget {
  PersonRow(this.entry) : super(key: ValueKey('person-${entry.id}'));

  final UserListEntry entry;

  /// Our pending request with the person, from GET /friends?status=outgoing
  /// and ?status=incoming (search results only carry `is_friend`).
  Friendship? _pending(WidgetRef ref) {
    for (final f in [
      ...?ref.watch(outgoingFriendRequestsProvider).value,
      ...?ref.watch(friendRequestsProvider).value,
    ]) {
      if (f.user.id == entry.id) return f;
    }
    return null;
  }

  Future<void> _onButton(
    BuildContext context,
    WidgetRef ref,
    Friendship? pending,
  ) async {
    final social = ref.read(socialActionsProvider);
    final name = entry.user.firstName;
    if (pending != null && pending.isOutgoing) {
      if (!await confirmCancelFriendRequest(context, name) ||
          !context.mounted) {
        return;
      }
      await runWithToast(
        context,
        () => social.declineOrRemoveFriend(pending.id),
        message: 'Friend request cancelled',
      );
      return;
    }
    if (pending != null) {
      await runWithToast(
        context,
        () => social.acceptFriend(pending.id),
        message: 'You and $name are now friends',
      );
      return;
    }
    await runWithToast(
      context,
      () => social.sendFriendRequest(entry.id),
      message: 'Friend request sent',
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = entry;
    final pending = e.isFriend ? null : _pending(ref);
    final String label;
    if (e.isFriend) {
      label = 'Friends';
    } else if (pending != null && pending.isOutgoing) {
      label = 'Requested';
    } else if (pending != null) {
      label = 'Accept';
    } else {
      label = 'Add';
    }
    return TappableRow(
      onTap: () => openUserProfile(context, e.id),
      child: TikumUserRow(
        initials: e.user.initials,
        avatarColor: avatarColorFor(e.id),
        name: e.user.name,
        subtitle: e.subtitle,
        trailing: RowButton(
          label: label,
          onPressed: e.isFriend ? null : () => _onButton(context, ref, pending),
        ),
      ),
    );
  }
}
