import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart' show ChatMediaItem, ChatMessage;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/chat_widgets.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../participants/participant_avatars.dart';

/// A page that loads more as it nears its end: [load] gets the page after
/// a cursor (null = the first), and the list grows until it returns a null
/// cursor.
mixin _Pages<W extends ConsumerStatefulWidget, T> on ConsumerState<W> {
  final items = <T>[];
  String? _cursor;
  bool _done = false, _loading = false;
  TikumApiException? error;

  /// Bumped on a new search, so an older page that answers late is dropped.
  int _generation = 0;

  Future<(List<T>, String?)> load(String? cursor);

  void restart() {
    _generation++;
    setState(() {
      items.clear();
      _cursor = null;
      _done = false;
      _loading = false;
      error = null;
    });
  }

  Future<void> more() async {
    if (_loading || _done) return;
    final generation = _generation;
    setState(() {
      _loading = true;
      error = null;
    });
    try {
      final (page, next) = await load(_cursor);
      if (!mounted || generation != _generation) return;
      setState(() {
        items.addAll(page);
        _cursor = next;
        _done = next == null;
        _loading = false;
      });
    } on Object catch (e) {
      // Anything else (a page the models can't read, say) ends the same
      // way, so the list never spins on with no Try again.
      if (!mounted || generation != _generation) return;
      setState(() {
        error = e is TikumApiException
            ? e
            : const TikumApiException(0, genericErrorMessage);
        _loading = false;
      });
    }
  }

  bool get done => _done;

  /// Loads the next page when the list is within a screen of its end;
  /// after a failed page only Try again loads it ([footer]).
  bool onScroll(ScrollNotification n) {
    if (error == null && n.metrics.extentAfter < n.metrics.viewportDimension) {
      unawaited(more());
    }
    return false;
  }

  Widget spinner() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 24),
    child: Center(
      child: CircularProgressIndicator(color: context.colors.accent),
    ),
  );

  /// The end of a list with more to load: a spinner, or the failed
  /// page's error with Try again.
  Widget footer() {
    final e = error;
    if (e == null) return spinner();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 24),
      child: Row(
        children: [
          Expanded(child: TikumErrorLine(e.message)),
          TikumTextButton(
            label: 'Try again',
            onPressed: () => unawaited(more()),
          ),
        ],
      ),
    );
  }

  Widget errorState() => TikumEmptyState(
    icon: TikumIcons.alert,
    title: error?.message ?? 'Something went wrong',
    action: TikumButton(
      label: 'Try again',
      variant: TikumButtonVariant.secondary,
      size: TikumButtonSize.medium,
      expand: false,
      onPressed: () => unawaited(more()),
    ),
  );
}

/// Search in a chat (chats.md § Search in a chat): from 2 characters, a
/// short pause after typing, the matching text messages newest first, more
/// as the list nears its end. Tapping one pops with its id, so the chat
/// scrolls to it.
class ChatSearchScreen extends ConsumerStatefulWidget {
  const ChatSearchScreen({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<ChatSearchScreen> createState() => _ChatSearchScreenState();
}

class _ChatSearchScreenState extends ConsumerState<ChatSearchScreen>
    with _Pages<ChatSearchScreen, ChatMessage> {
  Timer? _debounce;

  /// The query the list shows; under 2 characters, none.
  String _q = '';

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Future<(List<ChatMessage>, String?)> load(String? cursor) =>
      ref.read(chatActionsProvider).search(widget.chatId, _q, before: cursor);

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      final q = value.trim();
      if (q == _q) return;
      _q = q;
      restart();
      if (q.length >= 2) unawaited(more());
    });
  }

  /// [text] with each case-insensitive match of the query in bold accent.
  TextSpan _highlighted(String text, TextStyle base) {
    final lower = text.toLowerCase();
    final q = _q.toLowerCase();
    final spans = <TextSpan>[];
    var from = 0;
    while (q.isNotEmpty) {
      final at = lower.indexOf(q, from);
      if (at < 0) break;
      if (at > from) spans.add(TextSpan(text: text.substring(from, at)));
      spans.add(
        TextSpan(
          text: text.substring(at, at + q.length),
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: context.colors.accent,
          ),
        ),
      );
      from = at + q.length;
    }
    spans.add(TextSpan(text: text.substring(from)));
    return TextSpan(style: base, children: spans);
  }

  Widget _result(ChatMessage m) {
    final colors = context.colors;
    final who = m.isMine ? 'You' : m.sender.firstName;
    final when = daysFromToday(m.sentAt) == 0
        ? timeLabel(m.sentAt)
        : shortDateLabel(m.sentAt);
    return Semantics(
      button: true,
      label: '$who, $when: ${m.text}',
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('search-${m.id}'),
        onTap: () => context.pop(m.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TikumAvatar(
                m.sender.initials,
                size: 40,
                color: avatarColorFor(m.sender.id),
                photoUrl: m.sender.photoUrl,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text(who, style: TikumText.title16)),
                        Text(
                          when,
                          style: TikumText.mono11.copyWith(
                            color: colors.inkMuted,
                          ),
                        ),
                      ],
                    ),
                    Text.rich(
                      _highlighted(
                        m.text,
                        TikumText.body14.copyWith(color: colors.inkMuted),
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (_q.length < 2) {
      body = const SizedBox.shrink();
    } else if (error != null && items.isEmpty) {
      body = errorState();
    } else if (items.isEmpty && done) {
      body = const TikumEmptyState(
        icon: TikumIcons.search,
        title: 'No messages found',
      );
    } else {
      body = NotificationListener<ScrollNotification>(
        onNotification: onScroll,
        child: ListView.builder(
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: items.length + (done ? 0 : 1),
          itemBuilder: (context, i) =>
              i < items.length ? _result(items[i]) : footer(),
        ),
      );
    }
    return Scaffold(
      appBar: const TikumPageHeader(title: 'Search'),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TikumSearchField(
              hint: 'Search messages',
              autofocus: true,
              maxLength: 100,
              onChanged: _onChanged,
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }
}

/// A chat's photos and videos (chats.md § GET /chats/{id}/media), newest
/// first, three to a row, more as the grid nears its end. A tile opens the
/// media viewer at that item.
class ChatMediaScreen extends ConsumerStatefulWidget {
  const ChatMediaScreen({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<ChatMediaScreen> createState() => _ChatMediaScreenState();
}

class _ChatMediaScreenState extends ConsumerState<ChatMediaScreen>
    with _Pages<ChatMediaScreen, ChatMediaItem> {
  @override
  void initState() {
    super.initState();
    unawaited(more());
  }

  @override
  Future<(List<ChatMediaItem>, String?)> load(String? cursor) =>
      ref.read(chatActionsProvider).media(widget.chatId, cursor: cursor);

  /// The viewer pages through one message's attachments: [item]'s place
  /// among them, from the chat's loaded messages (0 when it isn't there).
  void _open(ChatMediaItem item) {
    final message = ref
        .read(chatMessagesProvider(widget.chatId))
        .value
        ?.where((m) => m.id == item.messageId)
        .firstOrNull;
    final index =
        message?.attachments.indexWhere((a) => a.id == item.attachment.id) ??
        -1;
    context.push(
      '/chat/${widget.chatId}/media/${item.messageId}/${index < 0 ? 0 : index}',
    );
  }

  Widget _tile(ChatMediaItem item) {
    final a = item.attachment;
    final seconds = a.durationSeconds;
    final duration = a.isVideo && seconds != null
        ? durationLabel(seconds)
        : null;
    final from = '${item.sender.firstName}, ${shortDateLabel(item.sentAt)}';
    return Semantics(
      button: true,
      label: a.isVideo
          ? 'Video${duration == null ? '' : ', $duration'}, from $from'
          : 'Photo from $from',
      excludeSemantics: true,
      child: GestureDetector(
        key: ValueKey('media-${a.id}'),
        onTap: () => _open(item),
        child: TikumMediaThumb(
          imagePath: a.imagePath,
          isVideo: a.isVideo,
          durationLabel: duration,
          width: double.infinity,
          height: double.infinity,
          radius: 4,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (error != null && items.isEmpty) {
      body = errorState();
    } else if (items.isEmpty && done) {
      body = const TikumEmptyState(
        icon: TikumIcons.image,
        title: 'No photos or videos yet',
      );
    } else if (items.isEmpty) {
      body = spinner();
    } else {
      body = NotificationListener<ScrollNotification>(
        onNotification: onScroll,
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 4,
                  crossAxisSpacing: 4,
                ),
                itemCount: items.length,
                itemBuilder: (context, i) => _tile(items[i]),
              ),
            ),
            if (error != null) SliverToBoxAdapter(child: footer()),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: const TikumPageHeader(title: 'Media'),
      body: body,
    );
  }
}
