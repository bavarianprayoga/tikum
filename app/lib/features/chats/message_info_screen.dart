import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart'
    show ChatMessage, ChatRoom, ProfileSummary;
import '../../core/motion.dart';
import '../../core/page_transitions.dart' show TikumSideInsets;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/chat_widgets.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/labels.dart';
import '../participants/participant_avatars.dart';

/// Message info opens from the right (long, standard) and goes back the
/// same way; it only fades under reduced motion.
Route<void> messageInfoRoute(BuildContext context, Widget page) {
  final reduced = TikumMotion.reduced(context);
  final length = TikumMotion.fadeOf(context, TikumMotion.long);
  return PageRouteBuilder<void>(
    transitionDuration: length,
    reverseTransitionDuration: length,
    pageBuilder: (_, _, _) => TikumSideInsets(child: page),
    transitionsBuilder: (context, animation, _, child) {
      if (reduced) return FadeTransition(opacity: animation, child: child);
      return SlideTransition(
        position: animation.drive(
          Tween(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).chain(CurveTween(curve: TikumMotion.standard)),
        ),
        child: DecoratedBox(
          decoration: const BoxDecoration(
            boxShadow: [
              BoxShadow(
                color: Color(0x4D000000),
                blurRadius: 30,
                offset: Offset(-12, 0),
              ),
            ],
          ),
          child: child,
        ),
      );
    },
  );
}

/// Message info for one of my messages: the message itself on the chat
/// wallpaper, then who has read it (a direct chat: "Read by" or "Not read
/// yet" with the other person; a group or session chat: both lists), then
/// when it was sent. A person opens their profile.
class MessageInfoScreen extends ConsumerWidget {
  const MessageInfoScreen({
    super.key,
    required this.chatId,
    required this.messageId,
    required this.bubble,
  });

  final String chatId;
  final String messageId;

  /// The message's bubble as the chat draws it, read-only.
  final Widget Function(ChatRoom room, ChatMessage m, String meId) bubble;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final room = ref.watch(chatProvider(chatId)).value;
    final message = ref
        .watch(chatMessagesProvider(chatId))
        .value
        ?.where((m) => m.id == messageId)
        .firstOrNull;
    final meId = ref.watch(meProvider).value?.id ?? '';

    final Widget body;
    if (room == null || message == null) {
      body = const SingleChildScrollView(
        child: TikumEmptyState(
          icon: TikumIcons.chat,
          title: "This message isn't in the chat anymore",
        ),
      );
    } else {
      body = ListView(
        // The wallpaper spans the screen. Each card owns its side margins.
        padding: EdgeInsets.only(bottom: TikumInsets.bottomGutter(context)),
        children: [
          TikumChatWallpaper(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: TikumSpace.page,
                vertical: TikumSpace.xl,
              ),
              child: AbsorbPointer(child: bubble(room, message, meId)),
            ),
          ),
          const SizedBox(height: TikumSpace.lg),
          ..._readCards(context, room, message, meId),
          _InfoCard(
            label: 'Sent',
            children: [
              Text(
                dayTimeLabel(message.sentAt),
                style: TikumText.mono12.copyWith(fontSize: 13),
              ),
            ],
          ),
        ],
      );
    }
    return Scaffold(
      appBar: const TikumChatHeader(title: 'Message info', showMore: false),
      body: body,
    );
  }

  List<Widget> _readCards(
    BuildContext context,
    ChatRoom room,
    ChatMessage m,
    String meId,
  ) {
    final readers = room.readersOf(m.sentAt, meId);
    final others = room.othersThan(meId);
    final unread = [
      for (final p in others)
        if (!readers.any((r) => r.id == p.id)) p,
    ];
    Widget person(ProfileSummary p) =>
        _PersonRow(person: p, onTap: () => context.push('/user/${p.id}'));

    if (room.isDirect) {
      final other = room.otherUser ?? others.firstOrNull;
      final read = readers.isNotEmpty;
      return [
        _InfoCard(
          label: read ? 'Read by' : 'Not read yet',
          icon: read ? TikumIcons.checkDouble : TikumIcons.check,
          read: read,
          children: [if (other != null) person(other)],
        ),
      ];
    }
    return [
      _InfoCard(
        label: 'Read by',
        icon: TikumIcons.checkDouble,
        read: true,
        children: readers.isEmpty
            ? [const _Muted('No one yet')]
            : [for (final p in readers) person(p)],
      ),
      _InfoCard(
        label: 'Not read yet',
        icon: TikumIcons.check,
        children: unread.isEmpty
            ? [const _Muted('Everyone has read it')]
            : [for (final p in unread) person(p)],
      ),
    ];
  }
}

/// A Surface card (radius 14) with a muted label, its tick in accent
/// once [read].
class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.label,
    this.icon,
    this.read = false,
    required this.children,
  });

  final String label;
  final TikumIcons? icon;
  final bool read;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final tick = icon;
    return Container(
      margin: TikumInsets.horizontal.copyWith(bottom: TikumSpace.lg),
      padding: const EdgeInsets.symmetric(
        horizontal: TikumSpace.md,
        vertical: TikumSpace.sm,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: const BorderRadius.all(Radius.circular(14)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (tick != null) ...[
                ExcludeSemantics(
                  child: TikumIcon(
                    tick,
                    size: 16,
                    color: read ? colors.accent : colors.inkMuted,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Semantics(
                header: true,
                child: Text(
                  label,
                  style: TikumText.body12SemiBold.copyWith(
                    fontSize: 12.5,
                    color: colors.inkMuted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: TikumSpace.sm),
          ...children,
        ],
      ),
    );
  }
}

/// A person in a card: 40px avatar, name and @username; a tap opens
/// their profile.
class _PersonRow extends StatelessWidget {
  const _PersonRow({required this.person, required this.onTap});

  final ProfileSummary person;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = person;
    return Semantics(
      button: true,
      label: p.name,
      hint: 'View profile',
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: const BorderRadius.all(Radius.circular(10)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                TikumAvatar(
                  p.initials,
                  size: 40,
                  color: avatarColorFor(p.id),
                  photoUrl: p.photoUrl,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TikumText.body15SemiBold,
                      ),
                      Text(
                        '@${p.username}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TikumText.body12.copyWith(
                          fontSize: 12.5,
                          color: context.colors.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Muted extends StatelessWidget {
  const _Muted(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Text(
      text,
      style: TikumText.body14.copyWith(color: context.colors.inkMuted),
    ),
  );
}
