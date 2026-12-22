import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderBase;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/widgets/feedback.dart';

/// Try again: loads those of [providers] that failed again, what the others
/// wait for first. The chats wait for my id from Me, for one: reloading only
/// them would give them Me's old error back.
void retryFailed(
  WidgetRef ref,
  List<ProviderBase<AsyncValue<Object?>>> providers,
) {
  for (final p in providers) {
    if (ref.read(p).hasError) ref.invalidate(p);
  }
}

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
  final provider = sessionProvider(sessionId);
  try {
    // A failed load is kept like an answer: ask again.
    retryFailed(ref, [provider]);
    final session = await readAnswer(ref, provider.future);
    if (!context.mounted ||
        router?.routerDelegate.currentConfiguration != origin ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    final chatId = session.chatRoomId;
    if (chatId == null) {
      showTikumToast(context, 'Join the session to see its chat');
      return;
    }
    context.push('/chat/$chatId');
  } on TikumApiException catch (e) {
    if (context.mounted) showTikumToast(context, e.message);
  }
}, key: ('session chat', sessionId));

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
}, key: ('direct chat', userId));
