import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart' show ChatRoom;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/chat_widgets.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../participants/participant_avatars.dart';
import '../users/friends_screen.dart';

/// The Social tab's side: 0 Messages, 1 Friends. A provider, not widget
/// state, so other screens can open the tab on Friends.
class SocialSegmentNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void select(int segment) => state = segment;
}

final socialSegmentProvider = NotifierProvider<SocialSegmentNotifier, int>(
  SocialSegmentNotifier.new,
);

/// Switches to the Social tab on Friends (Profile's friend count).
void openSocialFriends(BuildContext context, WidgetRef ref) {
  ref.read(socialSegmentProvider.notifier).select(1);
  context.go('/inbox');
}

/// Social tab ('/inbox'): search and a Messages · Friends switch. Messages
/// is the chat list sorted by last message, with a "Message requests" row
/// on top and an "Archived" section; Friends is [friendsListChildren]. The
/// search hint and the top-right button follow the switch.
class InboxScreen extends ConsumerStatefulWidget {
  const InboxScreen({super.key});

  @override
  ConsumerState<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends ConsumerState<InboxScreen> {
  String _query = '';

  bool _matches(String text) =>
      text.toLowerCase().contains(_query.trim().toLowerCase());

  void _open(ChatRoom c) => context.push('/chat/${c.id}');

  // ------------------------------------------------------------ rows

  Widget _row(ChatRoom c, String meId) {
    final time = c.isArchived || c.lastMessageAt == null
        ? ''
        : chatAgoLabel(c.lastMessageAt!);
    final session = c.session;
    if (c.isSession && session != null) {
      final date = shortDateLabel(session.startTime).split(' ');
      return TikumChatRow(
        key: ValueKey('chat-${c.id}'),
        type: TikumChatRowType.session,
        title: c.isArchived
            ? '${c.title} · ${shortDateLabel(session.startTime)}'
            : c.title,
        time: time,
        preview: c.isArchived ? (c.archivedNote ?? 'Read-only') : c.preview,
        unreadCount: c.isArchived ? 0 : c.unreadCount,
        day: date.first,
        month: date.last,
        categoryColor: TikumColors.category(session.category.slug),
        onTap: () => _open(c),
      );
    }
    if (c.isGroup) {
      final others = c.othersThan(meId);
      return TikumChatRow(
        key: ValueKey('chat-${c.id}'),
        type: TikumChatRowType.group,
        title: c.title,
        time: time,
        preview: c.preview,
        unreadCount: c.unreadCount,
        groupColors: (
          others.isEmpty ? TikumColors.accent : avatarColorFor(others[0].id),
          others.length < 2
              ? context.colors.inkSubtle
              : avatarColorFor(others[1].id),
        ),
        onTap: () => _open(c),
      );
    }
    final other = c.otherUser;
    return TikumChatRow(
      key: ValueKey('chat-${c.id}'),
      type: TikumChatRowType.dm,
      title: c.title,
      time: time,
      preview: c.preview,
      unreadCount: c.unreadCount,
      initials: other?.initials ?? initialsOf(c.title),
      avatarColor: other == null ? null : avatarColorFor(other.id),
      onTap: () => _open(c),
    );
  }

  /// "Message requests · From Andre and Nadia" row that opens
  /// '/message-requests'. Shown only while requests are waiting.
  Widget _requestsRow(List<ChatRoom> requests) {
    final names = [
      for (final c in requests.take(2)) c.request?.sender.firstName ?? c.title,
    ];
    final more = requests.length - names.length;
    final from = more > 0
        ? 'From ${names.join(', ')} and $more more'
        : 'From ${names.join(' and ')}';
    final colors = context.colors;
    void open() => context.push('/message-requests');

    return Semantics(
      button: true,
      label: 'Message requests. $from. ${requests.length} waiting',
      onTap: open,
      excludeSemantics: true,
      child: Material(
        color: colors.canvas,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Radius.circular(14)),
          side: BorderSide(color: colors.borderStrong),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: open,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colors.surfaceMuted,
                    shape: BoxShape.circle,
                  ),
                  child: const TikumIcon(TikumIcons.mail, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      const Text('Message requests', style: TikumText.title16),
                      Text(
                        from,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TikumText.body14.copyWith(
                          color: colors.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                TikumBadge(requests.length),
                const SizedBox(width: 4),
                TikumIcon(
                  TikumIcons.chevronRight,
                  size: 20,
                  color: colors.inkSubtle,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _loading() => const Padding(
    padding: EdgeInsets.symmetric(vertical: 32),
    child: Center(child: CircularProgressIndicator(color: TikumColors.accent)),
  );

  List<Widget> _messages(
    AsyncValue<List<ChatRoom>> async,
    List<ChatRoom> requests,
    String meId,
  ) {
    final top = [
      if (requests.isNotEmpty) ...[
        _requestsRow(requests),
        const SizedBox(height: 8),
      ],
    ];
    final chats = async.value;
    if (chats == null) {
      return [
        ...top,
        if (async.hasError)
          const TikumEmptyState(
            icon: TikumIcons.alert,
            title: "Couldn't load your chats",
          )
        else
          _loading(),
      ];
    }
    final shown = [
      for (final c in chats)
        if (_query.trim().isEmpty || _matches(c.title) || _matches(c.preview))
          c,
    ];
    final active = shown.where((c) => !c.isArchived).toList();
    final archived = shown.where((c) => c.isArchived).toList();
    if (shown.isEmpty) {
      return [
        ...top,
        TikumEmptyState(
          icon: TikumIcons.chat,
          title: _query.trim().isEmpty
              ? 'No chats yet'
              : 'No chats match "${_query.trim()}"',
          body: _query.trim().isEmpty
              ? 'Join a session or message a friend to start chatting.'
              : null,
        ),
      ];
    }
    return [
      ...top,
      for (final c in active) ...[_row(c, meId), const SizedBox(height: 8)],
      if (archived.isNotEmpty) ...[
        const SizedBox(height: 12),
        Semantics(
          header: true,
          child: Text('Archived', style: TikumText.title18),
        ),
        const SizedBox(height: 8),
        for (final c in archived) ...[_row(c, meId), const SizedBox(height: 8)],
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final chats = ref.watch(chatsProvider);
    final requests = ref.watch(chatRequestsProvider).value ?? const [];
    final meId = ref.watch(meProvider).value?.id ?? '';
    final friendRequestCount =
        ref.watch(friendRequestsProvider).value?.length ?? 0;
    final segment = ref.watch(socialSegmentProvider);
    final onMessages = segment == 0;
    // The search field is new per side, so its text goes with the switch.
    ref.listen(socialSegmentProvider, (_, _) => setState(() => _query = ''));

    // Pull to refresh (architecture.md § Data freshness).
    return RefreshIndicator(
      onRefresh: () {
        ref
          ..invalidate(chatRequestsProvider)
          ..invalidate(friendRequestsProvider)
          ..invalidate(friendsListProvider);
        return ref.refresh(chatsProvider.future);
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Row(
            children: [
              Expanded(
                child: TikumSearchField(
                  // A new field per side, so the other side's text doesn't carry.
                  key: ValueKey(segment),
                  hint: onMessages ? 'Search chats' : 'Search friends',
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              const SizedBox(width: 4),
              if (onMessages)
                TikumIconButton(
                  icon: TikumIcons.compose,
                  semanticLabel: 'New message',
                  onPressed: () => context.push('/new-message'),
                )
              else
                TikumIconButton(
                  icon: TikumIcons.userPlus,
                  semanticLabel: 'Add friends',
                  onPressed: () => context.push('/friends/add'),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TikumSegmentedControl(
            segments: const ['Messages', 'Friends'],
            selectedIndex: segment,
            badges: [null, friendRequestCount > 0 ? friendRequestCount : null],
            onChanged: ref.read(socialSegmentProvider.notifier).select,
          ),
          if (onMessages) ...[
            const SizedBox(height: 12),
            ..._messages(chats, requests, meId),
          ] else
            ...friendsListChildren(context, ref, _query),
        ],
      ),
    );
  }
}
