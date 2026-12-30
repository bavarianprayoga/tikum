import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart' show ChatRoom;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/pull_to_refresh.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/chat_widgets.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/profile_widgets.dart';
import '../../core/widgets/skeleton.dart';
import '../participants/participant_avatars.dart';
import '../users/report_sheet.dart' show confirmBlock;
import '../users/user_widgets.dart' show runWithToast;
import 'chat_navigation.dart' show retryFailed;

/// Message requests ('/message-requests', Figma 7b), opened from the row at
/// the top of the Social tab's Messages: each request with Block / Delete /
/// Accept.
class MessageRequestsScreen extends ConsumerWidget {
  const MessageRequestsScreen({super.key});

  /// A second tap would send a second PATCH, whose 409 toast replaces the
  /// first one's.
  Object _key(ChatRoom c) => ('chat request', c.id);

  // Declining is final (chats.md § PATCH /chats/{id}): no Undo. The card
  // says "Deleted", then folds when the list reloads without it.
  Future<bool> _delete(BuildContext context, WidgetRef ref, ChatRoom c) =>
      runWithToast(
        context,
        () => ref.read(chatActionsProvider).respondToRequest(c.id, false),
        key: _key(c),
        message: 'Message request deleted',
      );

  Future<bool> _accept(BuildContext context, WidgetRef ref, ChatRoom c) async {
    final ok = await runWithToast(
      context,
      () => ref.read(chatActionsProvider).respondToRequest(c.id, true),
      key: _key(c),
    );
    // Back from the chat returns to the Social tab, not this list.
    if (ok && context.mounted) context.pushReplacement('/chat/${c.id}');
    return ok;
  }

  /// An answered request says so, then folds away; the last one leaves the
  /// empty state.
  Widget _list(BuildContext context, WidgetRef ref, List<ChatRoom> requests) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TikumAnimatedColumn(
          key: const ValueKey('requests'),
          removeHold: TikumAnswerButtons.confirmHold,
          children: [
            for (final c in requests)
              Padding(
                key: ValueKey('request-${c.id}'),
                padding: const EdgeInsets.only(bottom: TikumSpace.sm),
                child: TikumRequestCard(
                  name: c.requester?.name ?? c.title,
                  initials: c.requester?.initials ?? initialsOf(c.title),
                  avatarColor: avatarColorFor(c.requester?.id ?? c.id),
                  photoUrl: c.requester?.photoUrl,
                  attendedText: '',
                  time: chatAgoLabel(c.lastMessageAt ?? c.createdAt),
                  message: c.preview,
                  onBlock: () => confirmBlock(
                    context,
                    ref,
                    c.otherUser?.id,
                    c.requester?.firstName ?? c.title,
                  ),
                  onDelete: () => _delete(context, ref, c),
                  onAccept: () => _accept(context, ref, c),
                ),
              ),
          ],
        ),
        if (requests.isEmpty)
          const TikumEmptyState(
            icon: TikumIcons.mail,
            title: 'No message requests',
            body: "Messages from people who aren't your friends show up here",
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(chatRequestsProvider);
    final requests = async.value;

    final children = <Widget>[
      Text(
        "People won't know you've read their message until you reply",
        style: TikumText.body13.copyWith(color: context.colors.inkMuted),
      ),
      const SizedBox(height: TikumSpace.lg),
      TikumHandoff(
        skeleton: const TikumRowsSkeleton(TikumRowKind.request, count: 3),
        child: requests != null
            ? _list(context, ref, requests)
            : async.hasError
            ? TikumLoadError(
                title:
                    "Couldn't load your message requests. Pull down to "
                    'try again.',
                onRetry: () =>
                    retryFailed(ref, [meProvider, chatRequestsProvider]),
                retrying: async.isLoading,
                centered: false,
              )
            : null,
      ),
    ];

    return Scaffold(
      appBar: const TikumPageHeader(title: 'Message requests'),
      body: TikumPullToRefresh(
        hasContent: requests != null,
        onRefresh: () {
          retryFailed(ref, [meProvider]);
          return ref.refresh(chatRequestsProvider.future);
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: TikumInsets.page,
          children: children,
        ),
      ),
    );
  }
}
