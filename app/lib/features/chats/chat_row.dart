import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart' show ChatRoom;
import '../../core/theme.dart';
import '../../core/widgets/chat_widgets.dart';
import '../participants/participant_avatars.dart';

/// [c]'s row, the same for every chat: its name, the time and text of the
/// last message, and the unread count, with a session's cover and date. In a
/// picker ([checked]) a check circle takes the place of the time, the pin and
/// the count.
TikumChatRow chatRow(
  BuildContext context,
  ChatRoom c,
  String meId, {
  Key? key,
  bool? checked,
  VoidCallback? onTap,
  VoidCallback? onLongPress,
}) {
  final picking = checked != null;
  final at = c.lastMessageAt;
  final session = c.session;
  final date = session == null
      ? const ['', '']
      : shortDateLabel(session.startTime).split(' ');
  final others = c.othersThan(meId);
  final other = c.otherUser;
  return TikumChatRow(
    key: key,
    type: c.isGroup
        ? TikumChatRowType.group
        : session != null
        ? TikumChatRowType.session
        : TikumChatRowType.dm,
    title: c.title,
    time: picking || at == null ? '' : chatAgoLabel(at),
    preview: c.preview,
    unreadCount: picking ? 0 : c.unreadCount,
    pinned: !picking && c.isPinned,
    checked: checked,
    day: date.first,
    month: date.last,
    imagePath: session?.coverImage ?? '',
    categoryColor: session == null
        ? TikumColors.violet
        : TikumColors.category(session.category.slug),
    groupColors: (
      others.isEmpty ? TikumColors.violet : avatarColorFor(others[0].id),
      others.length < 2
          ? context.colors.inkSubtle
          : avatarColorFor(others[1].id),
    ),
    initials: other?.initials ?? initialsOf(c.title),
    avatarColor: other == null ? null : avatarColorFor(other.id),
    photoUrl: other?.photoUrl,
    onTap: onTap,
    onLongPress: onLongPress,
  );
}
