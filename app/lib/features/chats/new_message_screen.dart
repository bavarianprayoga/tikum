import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart' show FriendEntry;
import '../../core/motion.dart';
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
import 'chat_navigation.dart' show retryFailed;

/// All my friends (GET /friends without a session).
final _allFriendsProvider = friendsProvider('');

List<FriendEntry> _filter(List<FriendEntry> friends, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return friends;
  return [
    for (final f in friends)
      if (f.user.name.toLowerCase().contains(q) ||
          f.user.username.toLowerCase().contains(q))
        f,
  ];
}

/// A tappable [TikumUserRow].
class _TapRow extends StatelessWidget {
  const _TapRow({super.key, required this.onTap, required this.child});

  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(onTap: onTap, child: child),
      ),
    );
  }
}

/// The rows of [shown], an empty state, or an error; null while the friends
/// load. [row] builds each.
List<Widget>? _friendRows(
  WidgetRef ref,
  AsyncValue<List<FriendEntry>> async,
  List<FriendEntry>? shown,
  String query,
  Widget Function(FriendEntry friend) row,
) {
  if (shown == null) {
    if (!async.hasError) return null;
    return [
      TikumLoadError(
        title: "Couldn't load your friends",
        onRetry: () =>
            retryFailed(ref, [friendsListProvider, _allFriendsProvider]),
        retrying: async.isLoading,
        centered: false,
      ),
    ];
  }
  if (shown.isEmpty) {
    return [
      TikumEmptyState(
        icon: TikumIcons.users,
        title: query.trim().isEmpty
            ? 'No friends yet'
            : 'No friends match "${query.trim()}"',
      ),
    ];
  }
  return [for (final f in shown) row(f)];
}

/// New message (Figma 12f): search friends, "New group chat", and friend
/// rows that open (or create) the direct chat.
class NewMessageScreen extends ConsumerStatefulWidget {
  const NewMessageScreen({super.key});

  @override
  ConsumerState<NewMessageScreen> createState() => _NewMessageScreenState();
}

class _NewMessageScreenState extends ConsumerState<NewMessageScreen> {
  String _query = '';
  bool _opening = false;

  Future<void> _openDirect(FriendEntry friend) async {
    setState(() => _opening = true);
    try {
      final id = await ref.read(chatActionsProvider).openDirect(friend.id);
      if (!mounted) return;
      context.pushReplacement('/chat/$id');
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() => _opening = false);
      showTikumToast(context, e.message);
    }
  }

  Future<void> _newGroup() async {
    final id = await context.push<String>('/new-message/group');
    if (id == null || !mounted) return;
    context.pushReplacement('/chat/$id');
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(_allFriendsProvider);
    final friends = async.value;
    final shown = friends == null ? null : _filter(friends, _query);

    return Scaffold(
      appBar: const TikumPageHeader(
        title: 'New message',
        leading: TikumHeaderLeading.close,
      ),
      body: ListView(
        padding: TikumInsets.page,
        children: [
          TikumSearchField(
            hint: 'Search by name or username',
            onChanged: (value) => setState(() => _query = value),
          ),
          const TikumSectionTitle('Friends'),
          _TapRow(
            onTap: _newGroup,
            child: const TikumUserRow(
              initials: '+',
              avatarIsSelf: true,
              name: 'New group chat',
              subtitle: 'Chat with several friends at once',
            ),
          ),
          ...handoffChildren(
            skeleton: const TikumRowsSkeleton(TikumRowKind.person),
            children: _friendRows(
              ref,
              async,
              shown,
              _query,
              (f) => _TapRow(
                key: ValueKey('friend-${f.id}'),
                onTap: _opening ? null : () => _openDirect(f),
                child: TikumUserRow(
                  initials: f.user.initials,
                  avatarColor: avatarColorFor(f.id),
                  photoUrl: f.user.photoUrl,
                  name: f.user.name,
                  subtitle: '@${f.user.username}',
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Group creator: name the group and check friends, then "Create group".
/// Pops with the new chat id. With [chatId] it adds friends to that group
/// instead ("Add members", POST /chats/{id}/members) and pops with true.
class NewGroupScreen extends ConsumerStatefulWidget {
  const NewGroupScreen({super.key, this.chatId});

  /// The group to add members to; null creates a group.
  final String? chatId;

  @override
  ConsumerState<NewGroupScreen> createState() => _NewGroupScreenState();
}

class _NewGroupScreenState extends ConsumerState<NewGroupScreen> {
  final TextEditingController _name = TextEditingController();
  final Set<String> _selected = {};
  String _query = '';
  bool _saving = false;

  /// Saved: the button shows its check before the page closes.
  bool _done = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _adding => widget.chatId != null;

  bool get _canCreate => !_saving && (_adding || _name.text.trim().isNotEmpty);

  /// A group chat has at most this many members, me included (chats.md §
  /// POST /chats/{id}/members).
  static const _maxMembers = 50;

  /// How many people can still be checked: 49 beside me in a new group, the
  /// free places in the group when adding.
  int get _room {
    final chatId = widget.chatId;
    final members = chatId == null
        ? 1
        : ref.read(chatProvider(chatId)).value?.memberCount ?? 1;
    return _maxMembers - members;
  }

  void _toggle(String id, int count) {
    if (!_selected.contains(id) && count >= _room) {
      showTikumToast(
        context,
        'A group chat can have up to $_maxMembers members',
      );
      return;
    }
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  Future<void> _showDone() {
    setState(() => _done = true);
    return Future<void>.delayed(TikumMotion.doneHold);
  }

  Future<void> _create(List<String> userIds) async {
    setState(() => _saving = true);
    try {
      final actions = ref.read(chatActionsProvider);
      final chatId = widget.chatId;
      if (chatId != null) {
        await actions.addMembers(chatId, userIds);
        if (!mounted) return;
        await _showDone();
        if (mounted) context.pop(true);
        return;
      }
      final id = await actions.createGroup(_name.text.trim(), userIds);
      if (!mounted) return;
      await _showDone();
      if (mounted) context.pop(id);
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showTikumToast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(_allFriendsProvider);
    // Adding: friends already in the group aren't offered.
    final chatId = widget.chatId;
    final members = chatId == null
        ? const <String>{}
        : {
            for (final u
                in ref.watch(chatProvider(chatId)).value?.members ?? const [])
              u.id,
          };
    final friends = async.value?.where((f) => !members.contains(f.id)).toList();
    final shown = friends == null ? null : _filter(friends, _query);
    // Someone checked can leave the list when the current friends replace the
    // kept ones: they have no row to uncheck, and the API would refuse all.
    final selected = [
      for (final f in friends ?? const <FriendEntry>[])
        if (_selected.contains(f.id)) f.id,
    ];
    final count = selected.length;

    return Scaffold(
      appBar: TikumPageHeader(
        title: _adding ? 'Add members' : 'New group chat',
      ),
      body: ListView(
        padding: TikumInsets.pageAboveBar,
        children: [
          if (!_adding) ...[
            TikumTextField(
              label: 'Group name',
              hint: 'e.g. Sunmori Crew',
              controller: _name,
              maxLength: 50,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: TikumSpace.lg),
          ],
          TikumSearchField(
            hint: 'Search by name or username',
            onChanged: (value) => setState(() => _query = value),
          ),
          TikumSectionTitle(
            'Friends',
            count: count == 0 ? null : '$count selected',
          ),
          ...handoffChildren(
            skeleton: const TikumRowsSkeleton(TikumRowKind.person),
            children: _friendRows(
              ref,
              async,
              shown,
              _query,
              (f) => Semantics(
                key: ValueKey('group-friend-${f.id}'),
                checked: _selected.contains(f.id),
                child: _TapRow(
                  onTap: _saving ? null : () => _toggle(f.id, count),
                  child: TikumUserRow(
                    initials: f.user.initials,
                    avatarColor: avatarColorFor(f.id),
                    photoUrl: f.user.photoUrl,
                    name: f.user.name,
                    subtitle: '@${f.user.username}',
                    trailing: _CheckCircle(checked: _selected.contains(f.id)),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: TikumActionBar(
        primaryLabel: _adding ? 'Add' : 'Create group',
        onPrimary: _canCreate && count > 0 ? () => _create(selected) : null,
        primaryBusy: _saving && !_done,
        primaryDone: _done,
      ),
    );
  }
}

class _CheckCircle extends StatelessWidget {
  const _CheckCircle({required this.checked});

  final bool checked;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 24,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: checked ? context.colors.ink : context.colors.surface,
        border: checked
            ? null
            : Border.all(color: context.colors.border, width: 1.5),
      ),
      child: checked
          ? TikumIcon(TikumIcons.check, size: 16, color: context.colors.onInk)
          : null,
    );
  }
}
