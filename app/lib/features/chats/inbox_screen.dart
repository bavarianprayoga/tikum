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
import '../participants/participant_avatars.dart';

/// Inbox tab (Figma 7a Messages, 7b Requests): search, compose, the chat
/// list sorted by last message with an "Archived" section, and message
/// requests with Block / Delete / Accept.
class InboxScreen extends ConsumerStatefulWidget {
  const InboxScreen({super.key});

  @override
  ConsumerState<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends ConsumerState<InboxScreen> {
  int _segment = 0;
  String _query = '';

  bool _matches(String text) =>
      text.toLowerCase().contains(_query.trim().toLowerCase());

  void _open(ChatRoom c) => context.push('/chat/${c.id}');

  // ------------------------------------------------------------ requests

  Future<void> _delete(ChatRoom c) async {
    final actions = ref.read(chatActionsProvider);
    try {
      // Declining is final (chats.md § PATCH /chats/{id}): no Undo.
      await actions.respondToRequest(c.id, false);
      if (!mounted) return;
      showTikumToast(context, 'Message request deleted');
    } on TikumApiException catch (e) {
      if (mounted) showTikumToast(context, e.message);
    }
  }

  Future<void> _accept(ChatRoom c) async {
    try {
      await ref.read(chatActionsProvider).respondToRequest(c.id, true);
      if (!mounted) return;
      setState(() => _segment = 0);
      _open(c);
    } on TikumApiException catch (e) {
      if (mounted) showTikumToast(context, e.message);
    }
  }

  void _confirmBlock(ChatRoom c) {
    final name = c.request?.sender.firstName ?? c.title;
    showTikumDialog<void>(
      context,
      builder: (dialogContext) => TikumDialog(
        title: 'Block $name?',
        body: "They can't message you or see your sessions.",
        confirmLabel: 'Block',
        onConfirm: () async {
          Navigator.of(dialogContext).pop();
          final userId = c.request?.sender.id ?? c.otherUser?.id;
          if (userId == null) return;
          try {
            await ref.read(socialActionsProvider).block(userId);
          } on TikumApiException catch (e) {
            if (mounted) showTikumToast(context, e.message);
            return;
          }
          // Their pending request goes with the block.
          try {
            await ref.read(chatActionsProvider).respondToRequest(c.id, false);
          } on TikumApiException catch (_) {
            // Already answered.
          }
          if (mounted) showTikumToast(context, '$name blocked');
        },
      ),
    );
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

  Widget _loading() => const Padding(
    padding: EdgeInsets.symmetric(vertical: 32),
    child: Center(child: CircularProgressIndicator(color: TikumColors.accent)),
  );

  List<Widget> _messages(AsyncValue<List<ChatRoom>> async, String meId) {
    final chats = async.value;
    if (chats == null) {
      return [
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

  List<Widget> _requests(AsyncValue<List<ChatRoom>> async) {
    final requests = async.value;
    if (requests == null) {
      return [
        if (async.hasError)
          const TikumEmptyState(
            icon: TikumIcons.alert,
            title: "Couldn't load your message requests",
          )
        else
          _loading(),
      ];
    }
    final shown = [
      for (final c in requests)
        if (_query.trim().isEmpty ||
            _matches(c.title) ||
            _matches(c.request?.message ?? ''))
          c,
    ];
    return [
      Text(
        "Senders won't know you've read their message until you reply.",
        style: TikumText.body13.copyWith(color: context.colors.inkMuted),
      ),
      const SizedBox(height: 12),
      if (shown.isEmpty)
        const TikumEmptyState(
          icon: TikumIcons.mail,
          title: 'No message requests',
          body: "Messages from people who aren't your friends show up here.",
        ),
      for (final c in shown) ...[
        TikumRequestCard(
          key: ValueKey('request-${c.id}'),
          name: c.request?.sender.name ?? c.title,
          initials: c.request?.sender.initials ?? initialsOf(c.title),
          avatarColor: avatarColorFor(c.request?.sender.id ?? c.id),
          attendedText: c.request?.attendedText ?? '',
          time: chatAgoLabel(c.lastMessageAt ?? c.createdAt),
          message: c.request?.message ?? c.preview,
          contextLine: c.request?.context,
          onBlock: () => _confirmBlock(c),
          onDelete: () => _delete(c),
          onAccept: () => _accept(c),
        ),
        const SizedBox(height: 8),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final chats = ref.watch(chatsProvider);
    final requests = ref.watch(chatRequestsProvider);
    final meId = ref.watch(meProvider).value?.id ?? '';
    final requestCount = requests.value?.length ?? 0;

    // Pull to refresh (architecture.md § Data freshness).
    return RefreshIndicator(
      onRefresh: () {
        ref.invalidate(chatRequestsProvider);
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
                  hint: 'Search chats',
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              const SizedBox(width: 4),
              TikumIconButton(
                icon: TikumIcons.compose,
                semanticLabel: 'New message',
                onPressed: () => context.push('/new-message'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TikumSegmentedControl(
            segments: const ['Messages', 'Requests'],
            selectedIndex: _segment,
            badges: [null, requestCount > 0 ? requestCount : null],
            onChanged: (i) => setState(() => _segment = i),
          ),
          const SizedBox(height: 12),
          if (_segment == 0)
            ..._messages(chats, meId)
          else
            ..._requests(requests),
        ],
      ),
    );
  }
}
