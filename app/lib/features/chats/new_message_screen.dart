import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart' show FriendEntry;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/rows.dart';
import '../participants/participant_avatars.dart';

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

Widget _friendsState(AsyncValue<List<FriendEntry>> async) {
  if (async.hasError) {
    return const TikumEmptyState(
      icon: TikumIcons.alert,
      title: "Couldn't load your friends",
    );
  }
  return const Padding(
    padding: EdgeInsets.symmetric(vertical: 32),
    child: Center(child: CircularProgressIndicator(color: TikumColors.accent)),
  );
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
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          TikumSearchField(
            hint: 'Search by name or username',
            onChanged: (value) => setState(() => _query = value),
          ),
          const SizedBox(height: 20),
          const TikumSectionTitle('Friends'),
          const SizedBox(height: 4),
          _TapRow(
            onTap: _newGroup,
            child: const TikumUserRow(
              initials: '+',
              avatarColor: TikumColors.surfaceMuted,
              name: 'New group chat',
              subtitle: 'Chat with several friends at once',
            ),
          ),
          if (shown == null)
            _friendsState(async)
          else if (shown.isEmpty)
            TikumEmptyState(
              icon: TikumIcons.users,
              title: _query.trim().isEmpty
                  ? 'No friends yet'
                  : 'No friends match "${_query.trim()}"',
            )
          else
            for (final f in shown)
              _TapRow(
                key: ValueKey('friend-${f.id}'),
                onTap: _opening ? null : () => _openDirect(f),
                child: TikumUserRow(
                  initials: f.user.initials,
                  avatarColor: avatarColorFor(f.id),
                  name: f.user.name,
                  subtitle: f.nextSessionLabel,
                ),
              ),
        ],
      ),
    );
  }
}

/// Group creator: name the group and check friends, then "Create group".
/// Pops with the new chat id.
class NewGroupScreen extends ConsumerStatefulWidget {
  const NewGroupScreen({super.key});

  @override
  ConsumerState<NewGroupScreen> createState() => _NewGroupScreenState();
}

class _NewGroupScreenState extends ConsumerState<NewGroupScreen> {
  final TextEditingController _name = TextEditingController();
  final Set<String> _selected = {};
  String _query = '';
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _canCreate =>
      !_saving && _name.text.trim().isNotEmpty && _selected.isNotEmpty;

  void _toggle(String id) {
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  Future<void> _create() async {
    setState(() => _saving = true);
    try {
      final id = await ref
          .read(chatActionsProvider)
          .createGroup(_name.text.trim(), _selected.toList());
      if (!mounted) return;
      context.pop(id);
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showTikumToast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(_allFriendsProvider);
    final friends = async.value;
    final shown = friends == null ? null : _filter(friends, _query);
    final count = _selected.length;

    return Scaffold(
      appBar: const TikumPageHeader(title: 'New group chat'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          TikumTextField(
            label: 'Group name',
            hint: 'e.g. Sunmori Crew',
            controller: _name,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 14),
          TikumSearchField(
            hint: 'Search by name or username',
            onChanged: (value) => setState(() => _query = value),
          ),
          const SizedBox(height: 20),
          TikumSectionTitle(
            'Friends',
            count: count == 0 ? null : '$count selected',
          ),
          const SizedBox(height: 4),
          if (shown == null)
            _friendsState(async)
          else if (shown.isEmpty)
            TikumEmptyState(
              icon: TikumIcons.users,
              title: _query.trim().isEmpty
                  ? 'No friends yet'
                  : 'No friends match "${_query.trim()}"',
            )
          else
            for (final f in shown)
              Semantics(
                key: ValueKey('group-friend-${f.id}'),
                checked: _selected.contains(f.id),
                child: _TapRow(
                  onTap: _saving ? null : () => _toggle(f.id),
                  child: TikumUserRow(
                    initials: f.user.initials,
                    avatarColor: avatarColorFor(f.id),
                    name: f.user.name,
                    subtitle: f.nextSessionLabel,
                    trailing: _CheckCircle(checked: _selected.contains(f.id)),
                  ),
                ),
              ),
        ],
      ),
      bottomNavigationBar: TikumActionBar(
        primaryLabel: 'Create group',
        onPrimary: _canCreate ? _create : null,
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
        color: checked ? TikumColors.ink : TikumColors.surface,
        border: checked
            ? null
            : Border.all(color: TikumColors.border, width: 1.5),
      ),
      child: checked
          ? const TikumIcon(
              TikumIcons.check,
              size: 16,
              color: TikumColors.onInk,
            )
          : null,
    );
  }
}
