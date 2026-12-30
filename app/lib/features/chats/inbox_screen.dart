import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart' show ChatRoom, ProfileSummary;
import '../../core/motion.dart';
import '../../core/pending.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/pull_to_refresh.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon_switcher.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/chat_widgets.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/illustration.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/skeleton.dart';
import '../../core/widgets/undo_toasts.dart';
import '../participants/participant_avatars.dart';
import '../users/friends_screen.dart';
import 'chat_navigation.dart' show retryFailed;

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

/// Social tab ('/inbox'): search and a Messages · Friends switch. Messages
/// is the chat list sorted by last message, with a "Message requests" row
/// on top and an "Archived" section; Friends is [friendsListChildren], whose
/// search also finds people who aren't friends yet. The search hint and the
/// top-right button follow the switch.
class InboxScreen extends ConsumerStatefulWidget {
  const InboxScreen({super.key});

  @override
  ConsumerState<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends ConsumerState<InboxScreen> with UndoToasts {
  String _query = '';
  final _scroll = ScrollController();

  /// Per side (0 Messages, 1 Friends): its rows fade in on its first load.
  final Map<int, FirstLoadReveal> _reveals = {};

  /// The Message requests row fades in only when it is there as Messages
  /// first builds; one that comes later grows in.
  FirstLoadReveal? _requestsReveal;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _matches(String text) =>
      text.toLowerCase().contains(_query.trim().toLowerCase());

  void _open(ChatRoom c) => context.push('/chat/${c.id}');

  /// Long press on a row: Pin or Unpin and Archive in Messages, Unarchive
  /// on a chat I archived. An archived session chat has none (chats.md §
  /// Pin and archive chats).
  static bool _hasOptions(ChatRoom c) => !c.isArchived && !c.isIncomingRequest;

  /// The held row steps forward, the rest blurs, and the menu opens under
  /// it: the view of a held message.
  Future<void> _openOptions(BuildContext row, ChatRoom c, String meId) async {
    final box = row.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    _RowAction? choice;
    TikumFocusAction action(TikumIcons icon, String label, _RowAction value) =>
        TikumFocusAction(
          icon: icon,
          label: label,
          onSelected: () => choice = value,
        );
    final chosen = await showTikumMessageFocus(
      context,
      rect: box.localToGlobal(Offset.zero) & box.size,
      isMe: false,
      label: 'Options for ${c.title}',
      bubble: (lift) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF000000).withValues(alpha: 0.4 * lift),
              blurRadius: 26,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: _chatRow(c, meId),
      ),
      actions: [
        if (c.isArchivedForMe)
          action(TikumIcons.archive, 'Unarchive chat', _RowAction.unarchive)
        else ...[
          action(
            TikumIcons.pushpin,
            c.isPinned ? 'Unpin chat' : 'Pin chat',
            c.isPinned ? _RowAction.unpin : _RowAction.pin,
          ),
          action(TikumIcons.archive, 'Archive chat', _RowAction.archive),
        ],
      ],
    );
    chosen?.onSelected();
    await _change(c, choice);
  }

  /// Saves [choice] for the chat. The row moves at once; a refusal moves it
  /// back.
  Future<void> _change(ChatRoom c, _RowAction? choice) async {
    if (choice == null || !mounted) return;
    final actions = ref.read(chatActionsProvider);
    try {
      await ref
          .read(pendingChatPlacesProvider.notifier)
          .hold(
            c.id,
            // Pinning unarchives, and archiving unpins.
            (
              isPinned: choice == _RowAction.pin,
              isArchivedForMe: choice == _RowAction.archive,
            ),
            () => switch (choice) {
              _RowAction.pin => actions.setPinned(c.id, true),
              _RowAction.unpin => actions.setPinned(c.id, false),
              _RowAction.archive => actions.setArchivedForMe(c.id, true),
              _RowAction.unarchive => actions.setArchivedForMe(c.id, false),
            },
            shownBy: [chatsProvider],
          );
    } on TikumApiException catch (e) {
      if (!mounted) return;
      showTikumToast(
        context,
        e.code == 'PIN_LIMIT' ? 'You can pin up to 3 chats' : e.message,
      );
      return;
    }
    if (!mounted) return;
    showTikumToast(context, switch (choice) {
      _RowAction.pin => 'Chat pinned',
      _RowAction.unpin => 'Chat unpinned',
      _RowAction.archive =>
        "Chat archived. You'll only hear about it when someone mentions "
            'you.',
      _RowAction.unarchive => 'Chat unarchived',
    });
  }

  /// [chats] with [pendingChatPlacesProvider] applied, in the API's order:
  /// pinned chats first, the rest by their last message (chats.md § GET
  /// /chats).
  List<ChatRoom> _withPending(List<ChatRoom> chats) {
    final pending = ref.watch(pendingChatPlacesProvider);
    if (pending.isEmpty) return chats;
    final changed = [
      for (final c in chats)
        if (pending[c.id] case final place?)
          c.withMine(
            isPinned: place.isPinned,
            isArchivedForMe: place.isArchivedForMe,
          )
        else
          c,
    ];
    DateTime at(ChatRoom c) => c.lastMessageAt ?? c.createdAt;
    final rest = changed.where((c) => !c.isPinned).toList()
      ..sort((a, b) => at(b).compareTo(at(a)));
    return [
      // A chat pinned just now goes on top.
      ...changed.where((c) => c.isPinned && pending.containsKey(c.id)),
      ...changed.where((c) => c.isPinned && !pending.containsKey(c.id)),
      ...rest,
    ];
  }

  Widget _row(ChatRoom c, String meId) => Builder(
    key: ValueKey('row-${c.id}'),
    builder: (row) => _chatRow(
      c,
      meId,
      onTap: () => _open(c),
      onLongPress: _hasOptions(c) ? () => _openOptions(row, c, meId) : null,
    ),
  );

  Widget _chatRow(
    ChatRoom c,
    String meId, {
    VoidCallback? onTap,
    VoidCallback? onLongPress,
  }) {
    final session = c.isArchived && c.isSession ? c.session : null;
    return chatRoomRow(
      context,
      c,
      meId,
      key: ValueKey('chat-${c.id}'),
      title: session == null
          ? c.title
          : '${c.title} · ${shortDateLabel(session.startTime)}',
      time: c.isArchived || c.lastMessageAt == null
          ? ''
          : chatAgoLabel(c.lastMessageAt!),
      preview: session == null ? c.preview : c.archivedNote,
      unreadCount: session == null ? c.unreadCount : 0,
      pinned: c.isPinned,
      onTap: onTap,
      onLongPress: onLongPress,
    );
  }

  /// "Message requests · From Andre and Nadia" row that opens
  /// '/message-requests'. Shown only while requests are waiting.
  Widget _requestsRow(List<ChatRoom> requests) {
    final names = [
      for (final c in requests.take(2)) c.requester?.firstName ?? c.title,
    ];
    final more = requests.length - names.length;
    final senders = more > 0
        ? '${names.join(', ')} and $more more'
        : names.join(' and ');
    final colors = context.colors;
    void open() => context.push('/message-requests');

    return Semantics(
      button: true,
      label: requests.length == 1
          ? '1 message request from $senders'
          : '${requests.length} message requests from $senders',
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
                    spacing: TikumSpace.xs,
                    children: [
                      const Text('Message requests', style: TikumText.title16),
                      Text(
                        'From $senders',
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

  List<Widget> _messages(
    AsyncValue<List<ChatRoom>> async,
    List<ChatRoom> requests,
    String meId,
    FirstLoadReveal reveal,
  ) {
    final requestsReveal = _requestsReveal ??= FirstLoadReveal(
      animate: reveal.animate,
    )..shown();
    // The "Message requests" row grows in when requests arrive and folds
    // away when the last one is handled.
    final top = TikumAnimatedColumn(
      key: const ValueKey('message-requests'),
      children: [
        if (requests.isNotEmpty)
          Padding(
            key: const ValueKey('message-requests-row'),
            padding: const EdgeInsets.only(bottom: TikumSpace.sm),
            child: FirstLoadFadeIn(
              index: 0,
              reveal: requestsReveal,
              child: _requestsRow(requests),
            ),
          ),
      ],
    );
    return [
      top,
      ...handoffChildren(
        key: const ValueKey('chats'),
        skeleton: const TikumRowsSkeleton(TikumRowKind.chat),
        fadeChild: false,
        children: _chats(async, meId, reveal),
      ),
    ];
  }

  /// The chats, or what stands in for them; null while they load. What is
  /// there when they first load fades in top down ([reveal]).
  List<Widget>? _chats(
    AsyncValue<List<ChatRoom>> async,
    String meId,
    FirstLoadReveal reveal,
  ) {
    var index = 0;
    Widget fade(Widget child) =>
        FirstLoadFadeIn(index: index++, reveal: reveal, child: child);
    final chats = async.value;
    if (chats == null) {
      if (!async.hasError) return null;
      return [
        fade(
          TikumLoadError(
            title: "Couldn't load your chats. Pull down to try again.",
            onRetry: () => retryFailed(ref, [meProvider, chatsProvider]),
            retrying: async.isLoading,
            centered: false,
          ),
        ),
      ];
    }
    reveal.shown();
    final shown = [
      for (final c in _withPending(chats))
        if (_query.trim().isEmpty || _matches(c.title) || _matches(c.preview))
          c,
    ];
    final active = shown.where((c) => !c.inArchivedSection).toList();
    final archived = shown.where((c) => c.inArchivedSection).toList();
    if (shown.isEmpty) {
      return [
        fade(
          TikumEmptyState(
            icon: TikumIcons.chat,
            illustration: _query.trim().isEmpty
                ? TikumIllustration.chats
                : null,
            title: _query.trim().isEmpty
                ? 'No chats yet'
                : 'No chats match "${_query.trim()}"',
            body: _query.trim().isEmpty
                ? 'Join a session or message a friend to start chatting'
                : null,
          ),
        ),
      ];
    }
    // A chat whose new message moves it up slides to its new place; one
    // that leaves the list folds away. Typing filters the rows at once.
    Widget rows(String key, List<ChatRoom> list) => TikumAnimatedColumn(
      key: ValueKey(key),
      filter: _query.trim(),
      children: [
        for (final c in list)
          Padding(
            key: ValueKey('chat-slot-${c.id}'),
            padding: const EdgeInsets.only(bottom: TikumSpace.sm),
            child: fade(_row(c, meId)),
          ),
      ],
    );
    return [
      rows('active-chats', active),
      if (archived.isNotEmpty) ...[
        // Completes the 8 px gap after a row or the tabs.
        const SizedBox(height: TikumSpace.lg),
        fade(
          Semantics(
            header: true,
            child: Text('Archived', style: TikumText.title18),
          ),
        ),
        const SizedBox(height: TikumSpace.sm),
      ],
      rows('archived-chats', archived),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final chats = ref.watch(chatsProvider);
    final requests = ref.watch(chatRequestsProvider).value ?? const [];
    final meId = ref.watch(meProvider).value?.id ?? '';
    final removing = ref.watch(removedProvider);
    final friendRequestCount =
        ref
            .watch(friendRequestsProvider)
            .value
            ?.where((r) => !removing.contains(r.id))
            .length ??
        0;
    final segment = ref.watch(socialSegmentProvider);
    final onMessages = segment == 0;
    // The search field is new per side, so its text goes with the switch;
    // the list starts again at the top.
    ref.listen(socialSegmentProvider, (previous, next) {
      setState(() => _query = '');
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
    final fade = TikumMotion.fadeOf(context, TikumMotion.short);
    // The side open first fades in on its first load, as does one opened
    // before its rows came; one opened with them only slides in.
    final reveal = _reveals.putIfAbsent(
      segment,
      () => FirstLoadReveal(
        animate:
            _reveals.isEmpty ||
            !(onMessages ? chats : ref.read(friendsListProvider)).hasValue,
      ),
    );

    // Pull to refresh (architecture.md § Data freshness).
    return TikumPullToRefresh(
      hasContent: onMessages
          ? chats.hasValue
          : ref.watch(friendsListProvider).hasValue,
      onRefresh: () {
        retryFailed(ref, [meProvider]);
        ref
          ..invalidate(chatsProvider)
          ..invalidate(chatRequestsProvider);
        for (final list in friendListProviders) {
          ref.invalidate(list);
        }
        // The list on screen says whether it worked.
        return onMessages
            ? ref.read(chatsProvider.future)
            : ref.read(friendsListProvider.future);
      },
      child: ListView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: TikumInsets.pageAboveBar,
        children: [
          Row(
            children: [
              Expanded(
                child: AnimatedSwitcher(
                  duration: fade,
                  reverseDuration: TikumMotion.exitOf(
                    context,
                    TikumMotion.short,
                  ),
                  child: TikumSearchField(
                    // A new field per side, so the other side's text doesn't carry.
                    key: ValueKey(segment),
                    hint: onMessages
                        ? 'Search chats'
                        : 'Search by name or username',
                    onChanged: (value) => setState(() => _query = value),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              TikumIconSwitcher(
                value: onMessages,
                child: onMessages
                    ? TikumIconButton(
                        key: const ValueKey('compose'),
                        icon: TikumIcons.compose,
                        semanticLabel: 'New message',
                        onPressed: () => context.push('/new-message'),
                      )
                    : TikumIconButton(
                        key: const ValueKey('add-friends'),
                        icon: TikumIcons.userPlus,
                        semanticLabel: 'Add friends',
                        onPressed: () => context.push('/friends/add'),
                      ),
              ),
            ],
          ),
          const SizedBox(height: TikumSpace.sm),
          TikumSegmentedControl(
            segments: const ['Messages', 'Friends'],
            selectedIndex: segment,
            badges: [null, friendRequestCount > 0 ? friendRequestCount : null],
            onChanged: ref.read(socialSegmentProvider.notifier).select,
          ),
          TikumTabSwitcher(
            tab: segment,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: onMessages
                  ? [
                      const SizedBox(height: TikumSpace.sm),
                      ..._messages(chats, requests, meId, reveal),
                    ]
                  : friendsListChildren(
                      context,
                      ref,
                      _query,
                      reveal: reveal,
                      owner: this,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A choice in a held Messages row's menu.
enum _RowAction { pin, unpin, archive, unarchive }

/// [c] as a row of the Inbox or of Forward to: a session chat with its date,
/// a group with two members' colours, or a direct chat with the person's
/// avatar.
Widget chatRoomRow(
  BuildContext context,
  ChatRoom c,
  String meId, {
  required Key key,
  String? title,
  String time = '',
  String? preview,
  int unreadCount = 0,
  bool pinned = false,
  bool? checked,
  VoidCallback? onTap,
  VoidCallback? onLongPress,
}) {
  final session = c.isSession ? c.session : null;
  final date = session == null
      ? null
      : shortDateLabel(session.startTime).split(' ');
  final direct = session == null && !c.isGroup;
  final other = direct ? c.otherUser : null;
  final others = c.isGroup ? c.othersThan(meId) : const <ProfileSummary>[];
  return TikumChatRow(
    key: key,
    type: session != null
        ? TikumChatRowType.session
        : c.isGroup
        ? TikumChatRowType.group
        : TikumChatRowType.dm,
    title: title ?? c.title,
    time: time,
    preview: preview ?? c.preview,
    unreadCount: unreadCount,
    day: date?.first ?? '',
    month: date?.last ?? '',
    categoryColor: session == null
        ? TikumColors.violet
        : TikumColors.category(session.category.slug),
    groupColors: c.isGroup
        ? (
            others.isEmpty ? TikumColors.violet : avatarColorFor(others[0].id),
            others.length < 2
                ? context.colors.inkSubtle
                : avatarColorFor(others[1].id),
          )
        : null,
    initials: direct ? other?.initials ?? initialsOf(c.title) : '',
    avatarColor: other == null ? null : avatarColorFor(other.id),
    photoUrl: other?.photoUrl,
    pinned: pinned,
    checked: checked,
    onTap: onTap,
    onLongPress: onLongPress,
  );
}
