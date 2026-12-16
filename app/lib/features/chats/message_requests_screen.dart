import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart' show ChatRoom;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/chat_widgets.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../participants/participant_avatars.dart';
import '../users/report_sheet.dart' show blockDialogMessage;

/// Message requests ('/message-requests', Figma 7b), opened from the row at
/// the top of the Social tab's Messages: each request with Block / Delete /
/// Accept.
class MessageRequestsScreen extends ConsumerWidget {
  const MessageRequestsScreen({super.key});

  // runOnce: a second tap would send a second PATCH, whose 409 toast
  // replaces the first one's.
  Future<void> _delete(BuildContext context, WidgetRef ref, ChatRoom c) =>
      runOnce(() async {
        try {
          // Declining is final (chats.md § PATCH /chats/{id}): no Undo.
          await ref.read(chatActionsProvider).respondToRequest(c.id, false);
          if (!context.mounted) return;
          showTikumToast(context, 'Message request deleted');
          // The row stays until the list reloads: still ignore taps.
          await ref
              .read(chatRequestsProvider.future)
              .then((_) {}, onError: (Object _) {});
        } on TikumApiException catch (e) {
          if (context.mounted) showTikumToast(context, e.message);
        }
      });

  Future<void> _accept(BuildContext context, WidgetRef ref, ChatRoom c) =>
      runOnce(() async {
        try {
          await ref.read(chatActionsProvider).respondToRequest(c.id, true);
          // Back from the chat returns to the Social tab, not this list.
          if (context.mounted) context.pushReplacement('/chat/${c.id}');
        } on TikumApiException catch (e) {
          if (context.mounted) showTikumToast(context, e.message);
        }
      });

  void _confirmBlock(BuildContext context, WidgetRef ref, ChatRoom c) {
    final name = c.request?.sender.firstName ?? c.title;
    showTikumDialog<void>(
      context,
      builder: (dialogContext) => TikumDialog(
        title: 'Block $name?',
        body: blockDialogMessage,
        confirmLabel: 'Block',
        onConfirm: () async {
          Navigator.of(dialogContext).pop();
          final userId = c.request?.sender.id ?? c.otherUser?.id;
          if (userId == null) return;
          // Read before the awaits: the decline still runs if the user
          // leaves this screen while the block is in flight.
          final social = ref.read(socialActionsProvider);
          final chats = ref.read(chatActionsProvider);
          try {
            await social.block(userId);
          } on TikumApiException catch (e) {
            if (context.mounted) showTikumToast(context, e.message);
            return;
          }
          // Their pending request goes with the block.
          try {
            await chats.respondToRequest(c.id, false);
          } on TikumApiException catch (_) {
            // Already answered.
          }
          if (context.mounted) showTikumToast(context, '$name blocked');
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(chatRequestsProvider);
    final requests = async.value;

    final children = <Widget>[
      Text(
        "Senders won't know you've read their message until you reply.",
        style: TikumText.body13.copyWith(color: context.colors.inkMuted),
      ),
      const SizedBox(height: 12),
      if (requests == null)
        async.hasError
            ? const TikumEmptyState(
                icon: TikumIcons.alert,
                title: "Couldn't load your message requests",
              )
            : Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(
                  child: CircularProgressIndicator(
                    color: context.colors.accent,
                  ),
                ),
              )
      else if (requests.isEmpty)
        const TikumEmptyState(
          icon: TikumIcons.mail,
          title: 'No message requests',
          body: "Messages from people who aren't your friends show up here.",
        )
      else
        for (final c in requests) ...[
          TikumRequestCard(
            key: ValueKey('request-${c.id}'),
            name: c.request?.sender.name ?? c.title,
            initials: c.request?.sender.initials ?? initialsOf(c.title),
            avatarColor: avatarColorFor(c.request?.sender.id ?? c.id),
            photoUrl: c.request?.sender.photoUrl,
            attendedText: c.request?.attendedText ?? '',
            time: chatAgoLabel(c.lastMessageAt ?? c.createdAt),
            message: c.request?.message ?? c.preview,
            contextLine: c.request?.context,
            onBlock: () => _confirmBlock(context, ref, c),
            onDelete: () => _delete(context, ref, c),
            onAccept: () => _accept(context, ref, c),
          ),
          const SizedBox(height: 8),
        ],
    ];

    return Scaffold(
      appBar: const TikumPageHeader(title: 'Message requests'),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(chatRequestsProvider.future),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: children,
        ),
      ),
    );
  }
}
