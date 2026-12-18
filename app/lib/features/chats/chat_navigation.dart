import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/widgets/feedback.dart';

/// Opens the chat of a session ("Chat", "Open chat", "View chat
/// (read-only)") from the Session's `chat_room_id`, which is set only for
/// the host and joined participants. A second tap while it loads is
/// ignored, so the chat opens once.
Future<void> openSessionChat(
  BuildContext context,
  WidgetRef ref,
  String sessionId,
) => runOnce(() async {
  final router = GoRouter.maybeOf(context);
  final origin = router?.routerDelegate.currentConfiguration;
  try {
    final session = await ref.read(sessionProvider(sessionId).future);
    if (!context.mounted ||
        router?.routerDelegate.currentConfiguration != origin ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    final chatId = session.chatRoomId;
    if (chatId == null) {
      showTikumToast(context, 'Join the session to see its chat.');
      return;
    }
    context.push('/chat/$chatId');
  } on TikumApiException catch (e) {
    if (context.mounted) showTikumToast(context, e.message);
  }
});

/// Opens (or creates) the direct chat with [userId] ("Contact host", the
/// chat icon on a person row), once per tap burst like [openSessionChat].
Future<void> openDirectChat(
  BuildContext context,
  WidgetRef ref,
  String userId,
) => runOnce(() async {
  final router = GoRouter.maybeOf(context);
  final origin = router?.routerDelegate.currentConfiguration;
  try {
    final chatId = await ref.read(chatActionsProvider).openDirect(userId);
    if (!context.mounted ||
        router?.routerDelegate.currentConfiguration != origin ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    context.push('/chat/$chatId');
  } on TikumApiException catch (e) {
    if (context.mounted) showTikumToast(context, e.message);
  }
});
