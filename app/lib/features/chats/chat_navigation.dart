import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/widgets/feedback.dart';

/// Opens the chat of a session ("Chat", "Open chat", "View chat
/// (read-only)"). Shows the API error as a toast, e.g. when I neither host
/// nor joined the session.
Future<void> openSessionChat(
  BuildContext context,
  WidgetRef ref,
  String sessionId,
) async {
  try {
    final chatId = await ref.read(sessionChatIdProvider(sessionId).future);
    if (!context.mounted) return;
    context.push('/chat/$chatId');
  } on TikumApiException catch (e) {
    if (context.mounted) showTikumToast(context, e.message);
  }
}

/// Opens (or creates) the direct chat with [userId] ("Contact host", the
/// chat icon on a person row).
Future<void> openDirectChat(
  BuildContext context,
  WidgetRef ref,
  String userId,
) async {
  try {
    final chatId = await ref.read(chatActionsProvider).openDirect(userId);
    if (!context.mounted) return;
    context.push('/chat/$chatId');
  } on TikumApiException catch (e) {
    if (context.mounted) showTikumToast(context, e.message);
  }
}
