import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart' show BlockedUser, ChatLocation, ChatRoom;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/chat_widgets.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../participants/participant_avatars.dart';

/// How many chats one message can be forwarded to (chats.md § Forwarding).
const maxForwardChats = 5;

/// The chats a message can be forwarded to: the ones I can write in, with
/// message requests to me and direct chats with people I blocked
/// ([blocked], user ids) left out.
List<ChatRoom> forwardTargets(List<ChatRoom> rooms, Set<String> blocked) => [
  for (final c in rooms)
    if (!c.isReadOnly &&
        !c.isIncomingRequest &&
        !blocked.contains(c.otherUser?.id))
      c,
];

/// "Forward to", full screen over the chat. Pops with the ids of the chats
/// [text] (and [location], a shared one's point) went to, or null when
/// closed.
Route<List<String>> forwardRoute(String text, {ChatLocation? location}) =>
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => ForwardScreen(text: text, location: location),
    );

/// Forward to: my chats as on the Inbox, each with a check circle, and a
/// search by title. Up to [maxForwardChats] can be ticked; Send puts
/// [text] in each one's outbox as a new message with the "Forwarded" label
/// (`is_forwarded: true`) and pops with their ids. A send that fails stays
/// "Not sent" in its own chat.
class ForwardScreen extends ConsumerStatefulWidget {
  const ForwardScreen({super.key, required this.text, this.location});

  /// The text message being forwarded, or a shared location's caption.
  final String text;

  /// A shared location's point, sent again as it was.
  final ChatLocation? location;

  @override
  ConsumerState<ForwardScreen> createState() => _ForwardScreenState();
}

class _ForwardScreenState extends ConsumerState<ForwardScreen> {
  String _query = '';

  /// The ticked chats, in the order they were ticked.
  final List<String> _picked = [];

  void _toggle(ChatRoom c) {
    if (_picked.contains(c.id)) {
      setState(() => _picked.remove(c.id));
      return;
    }
    if (_picked.length >= maxForwardChats) {
      showTikumToast(context, 'You can forward to up to 5 chats.');
      return;
    }
    setState(() => _picked.add(c.id));
  }

  void _send() {
    if (_picked.isEmpty) return;
    final picked = List<String>.of(_picked);
    for (final id in picked) {
      ref
          .read(chatOutboxProvider(id).notifier)
          .send(widget.text, isForwarded: true, location: widget.location);
    }
    Navigator.of(context).pop(picked);
  }

  /// [c] drawn like its Inbox row, without the time and the unread count.
  Widget _row(ChatRoom c, String meId) {
    final checked = _picked.contains(c.id);
    void toggle() => _toggle(c);
    final session = c.session;
    if (c.isSession && session != null) {
      final date = shortDateLabel(session.startTime).split(' ');
      return TikumChatRow(
        key: ValueKey('forward-${c.id}'),
        type: TikumChatRowType.session,
        title: c.title,
        time: '',
        preview: c.preview,
        day: date.first,
        month: date.last,
        categoryColor: TikumColors.category(session.category.slug),
        checked: checked,
        onTap: toggle,
      );
    }
    if (c.isGroup) {
      final others = c.othersThan(meId);
      return TikumChatRow(
        key: ValueKey('forward-${c.id}'),
        type: TikumChatRowType.group,
        title: c.title,
        time: '',
        preview: c.preview,
        groupColors: (
          others.isEmpty ? TikumColors.violet : avatarColorFor(others[0].id),
          others.length < 2
              ? context.colors.inkSubtle
              : avatarColorFor(others[1].id),
        ),
        checked: checked,
        onTap: toggle,
      );
    }
    final other = c.otherUser;
    return TikumChatRow(
      key: ValueKey('forward-${c.id}'),
      type: TikumChatRowType.dm,
      title: c.title,
      time: '',
      preview: c.preview,
      initials: other?.initials ?? initialsOf(c.title),
      avatarColor: other == null ? null : avatarColorFor(other.id),
      photoUrl: other?.photoUrl,
      checked: checked,
      onTap: toggle,
    );
  }

  /// The picked chats' names and Send.
  Widget _bottomBar(List<ChatRoom> rooms) {
    final colors = context.colors;
    final names = [
      for (final id in _picked)
        ?rooms.where((c) => c.id == id).firstOrNull?.title,
    ];
    final inset = MediaQuery.of(context).padding.bottom;
    final bottom = inset + 12 > 28 ? inset + 12 : 28.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, bottom),
        child: Row(
          children: [
            Expanded(
              child: Text(
                names.isEmpty
                    ? 'Pick up to $maxForwardChats chats'
                    : names.join(', '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TikumText.body13.copyWith(
                  color: names.isEmpty ? colors.inkMuted : colors.ink,
                ),
              ),
            ),
            const SizedBox(width: 12),
            TikumButton(
              label: 'Send',
              expand: false,
              onPressed: _picked.isEmpty ? null : _send,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(chatsProvider);
    final meId = ref.watch(meProvider).value?.id ?? '';
    final blocked = {
      for (final b
          in ref.watch(blockedUsersProvider).value ?? const <BlockedUser>[])
        b.userId,
    };
    final rooms = forwardTargets(async.value ?? const [], blocked);
    final q = _query.trim().toLowerCase();
    final shown = [
      for (final c in rooms)
        if (q.isEmpty || c.title.toLowerCase().contains(q)) c,
    ];

    final Widget list;
    if (async.value == null) {
      list = async.hasError
          ? const TikumEmptyState(
              icon: TikumIcons.alert,
              title: "Couldn't load your chats",
            )
          : Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Center(
                child: CircularProgressIndicator(color: context.colors.accent),
              ),
            );
    } else if (shown.isEmpty) {
      list = TikumEmptyState(
        icon: TikumIcons.chat,
        title: q.isEmpty ? 'No chats yet' : 'No chats match "${_query.trim()}"',
      );
    } else {
      list = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final c in shown)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _row(c, meId),
            ),
        ],
      );
    }

    return Scaffold(
      appBar: const TikumPageHeader(
        title: 'Forward to',
        leading: TikumHeaderLeading.close,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          TikumSearchField(
            hint: 'Search chats',
            onChanged: (value) => setState(() => _query = value),
          ),
          const SizedBox(height: 12),
          list,
        ],
      ),
      bottomNavigationBar: _bottomBar(rooms),
    );
  }
}
