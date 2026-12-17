import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart' show ChatRoom;
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/icon_switcher.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/chat_widgets.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/illustration.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/motion_widgets.dart';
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

class _InboxScreenState extends ConsumerState<InboxScreen> {
  String _query = '';
  final _scroll = ScrollController();

  /// Whether the last switch went from Messages to Friends.
  bool _forward = true;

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
  VoidCallback? _optionsOf(ChatRoom c) =>
      c.isArchived || c.isIncomingRequest ? null : () => _openOptions(c);

  Future<void> _openOptions(ChatRoom c) async {
    final choice = await showTikumSheet<_RowAction>(
      context,
      builder: (sheetContext) {
        void pick(_RowAction a) => Navigator.of(sheetContext).pop(a);
        return TikumSheet(
          title: c.title,
          children: [
            if (c.isArchivedForMe)
              TikumSheetActionRow(
                icon: TikumIcons.archive,
                label: 'Unarchive chat',
                onTap: () => pick(_RowAction.unarchive),
              )
            else ...[
              TikumSheetActionRow(
                icon: TikumIcons.pushpin,
                label: c.isPinned ? 'Unpin chat' : 'Pin chat',
                onTap: () =>
                    pick(c.isPinned ? _RowAction.unpin : _RowAction.pin),
              ),
              TikumSheetActionRow(
                icon: TikumIcons.archive,
                label: 'Archive chat',
                onTap: () => pick(_RowAction.archive),
              ),
            ],
          ],
        );
      },
    );
    if (choice == null || !mounted) return;
    final actions = ref.read(chatActionsProvider);
    try {
      await switch (choice) {
        _RowAction.pin => actions.setPinned(c.id, true),
        _RowAction.unpin => actions.setPinned(c.id, false),
        _RowAction.archive => actions.setArchivedForMe(c.id, true),
        _RowAction.unarchive => actions.setArchivedForMe(c.id, false),
      };
    } on TikumApiException catch (e) {
      if (!mounted) return;
      showTikumToast(
        context,
        e.code == 'PIN_LIMIT' ? 'You can pin up to 3 chats.' : e.message,
      );
      return;
    }
    if (!mounted) return;
    showTikumToast(context, switch (choice) {
      _RowAction.pin => 'Chat pinned',
      _RowAction.unpin => 'Chat unpinned',
      _RowAction.archive =>
        "Chat archived. You won't get notifications unless you're mentioned.",
      _RowAction.unarchive => 'Chat unarchived',
    });
  }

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
        pinned: c.isPinned,
        onTap: () => _open(c),
        onLongPress: _optionsOf(c),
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
          others.isEmpty ? TikumColors.violet : avatarColorFor(others[0].id),
          others.length < 2
              ? context.colors.inkSubtle
              : avatarColorFor(others[1].id),
        ),
        pinned: c.isPinned,
        onTap: () => _open(c),
        onLongPress: _optionsOf(c),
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
      photoUrl: other?.photoUrl,
      pinned: c.isPinned,
      onTap: () => _open(c),
      onLongPress: _optionsOf(c),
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

  Widget _loading() => Padding(
    padding: EdgeInsets.symmetric(vertical: 32),
    child: Center(
      child: CircularProgressIndicator(color: context.colors.accent),
    ),
  );

  List<Widget> _messages(
    AsyncValue<List<ChatRoom>> async,
    List<ChatRoom> requests,
    String meId,
  ) {
    // The "Message requests" row grows in when requests arrive and folds
    // away when the last one is handled.
    final top = TikumAnimatedColumn(
      key: const ValueKey('message-requests'),
      children: [
        if (requests.isNotEmpty)
          Padding(
            key: const ValueKey('message-requests-row'),
            padding: const EdgeInsets.only(bottom: 8),
            child: _requestsRow(requests),
          ),
      ],
    );
    final chats = async.value;
    if (chats == null) {
      return [
        top,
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
    final active = shown.where((c) => !c.inArchivedSection).toList();
    final archived = shown.where((c) => c.inArchivedSection).toList();
    if (shown.isEmpty) {
      return [
        top,
        TikumEmptyState(
          icon: TikumIcons.chat,
          illustration: _query.trim().isEmpty ? TikumIllustration.chats : null,
          title: _query.trim().isEmpty
              ? 'No chats yet'
              : 'No chats match "${_query.trim()}"',
          body: _query.trim().isEmpty
              ? 'Join a session or message a friend to start chatting.'
              : null,
        ),
      ];
    }
    // A chat whose new message moves it up slides to its new place; one
    // that leaves the list folds away.
    Widget rows(String key, List<ChatRoom> list) => TikumAnimatedColumn(
      key: ValueKey(key),
      children: [
        for (final c in list)
          Padding(
            key: ValueKey('chat-slot-${c.id}'),
            padding: const EdgeInsets.only(bottom: 8),
            child: _row(c, meId),
          ),
      ],
    );
    return [
      top,
      rows('active-chats', active),
      if (archived.isNotEmpty) ...[
        const SizedBox(height: 12),
        Semantics(
          header: true,
          child: Text('Archived', style: TikumText.title18),
        ),
        const SizedBox(height: 8),
      ],
      rows('archived-chats', archived),
    ];
  }

  /// One side of the switch: the Messages list or [friendsListChildren].
  Widget _side(int segment, List<Widget> children) => Column(
    key: ValueKey(segment),
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: children,
  );

  /// The new side comes in from the tapped side: both sides move 8% of the
  /// width away from it while they crossfade. The old side takes no taps
  /// and is hidden from screen readers while it leaves.
  Widget _switcher(int segment, Widget child) {
    return AnimatedSwitcher(
      duration: TikumMotion.of(context, TikumMotion.medium),
      reverseDuration: TikumMotion.exitOf(context, TikumMotion.medium),
      switchInCurve: TikumMotion.enter,
      // The leaving side runs its animation backwards.
      switchOutCurve: TikumMotion.exit.flipped,
      // Both sides start at the top, so the new side doesn't jump when the
      // old one is taller.
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        fit: StackFit.passthrough,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, animation) {
        final entering = child.key == ValueKey(segment);
        final dx = entering == _forward ? 0.08 : -0.08;
        return IgnorePointer(
          ignoring: !entering,
          child: ExcludeSemantics(
            excluding: !entering,
            child: FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: Offset(dx, 0),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ),
          ),
        );
      },
      child: child,
    );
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
    // The search field is new per side, so its text goes with the switch;
    // the list starts again at the top.
    ref.listen(socialSegmentProvider, (previous, next) {
      setState(() {
        _query = '';
        _forward = next > (previous ?? 0);
      });
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
    final fade = TikumMotion.fadeOf(context, TikumMotion.short);

    // Pull to refresh (architecture.md § Data freshness).
    return RefreshIndicator(
      onRefresh: () {
        ref
          ..invalidate(chatRequestsProvider)
          ..invalidate(userSearchProvider);
        for (final list in friendListProviders) {
          ref.invalidate(list);
        }
        return ref.refresh(chatsProvider.future);
      },
      child: ListView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Row(
            children: [
              Expanded(
                child: AnimatedSwitcher(
                  duration: fade,
                  child: TikumSearchField(
                    // A new field per side, so the other side's text doesn't carry.
                    key: ValueKey(segment),
                    hint: onMessages
                        ? 'Search chats'
                        : 'Search friends and people',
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
          const SizedBox(height: 12),
          TikumSegmentedControl(
            segments: const ['Messages', 'Friends'],
            selectedIndex: segment,
            badges: [null, friendRequestCount > 0 ? friendRequestCount : null],
            onChanged: ref.read(socialSegmentProvider.notifier).select,
          ),
          _switcher(
            segment,
            onMessages
                ? _side(segment, [
                    const SizedBox(height: 12),
                    ..._messages(chats, requests, meId),
                  ])
                : _side(segment, friendsListChildren(context, ref, _query)),
          ),
        ],
      ),
    );
  }
}

/// A choice in a Messages row's long-press sheet.
enum _RowAction { pin, unpin, archive, unarchive }
