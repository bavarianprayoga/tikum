import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart' show ChatMediaItem, ChatMessage;
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/chat_widgets.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/grow_clip.dart';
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

  /// What is on screen is the last search's, until the new one's first page
  /// (or its error) is in.
  bool _stale = false;
  bool get stale => _stale;

  Future<(List<T>, String?)> load(String? cursor);

  /// Empties the list. With [keep] it stays, [stale], for the search that
  /// [more] starts next.
  void restart({bool keep = false}) {
    _generation++;
    setState(() {
      _stale = keep && (_done || items.isNotEmpty);
      if (!_stale) _clear();
      _cursor = null;
      _loading = false;
      error = null;
    });
  }

  void _clear() {
    items.clear();
    _done = false;
    _stale = false;
  }

  Future<void> more() async {
    if (_loading || (_done && !_stale)) return;
    final generation = _generation;
    setState(() {
      _loading = true;
      error = null;
    });
    try {
      final (page, next) = await load(_cursor);
      if (!mounted || generation != _generation) return;
      setState(() {
        if (_stale) _clear();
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
        if (_stale) _clear();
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
    padding: const EdgeInsets.symmetric(vertical: TikumSpace.xl),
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
      padding: TikumInsets.page.copyWith(top: TikumSpace.lg),
      child: _errorRow(e.message),
    );
  }

  Widget _errorRow(String message) => Row(
    children: [
      Expanded(child: TikumErrorLine(message)),
      TikumTextButton(label: 'Try again', onPressed: () => unawaited(more())),
    ],
  );

  Widget errorState() {
    final message = error?.message ?? "Couldn't load these messages";
    return fitted(
      TikumEmptyState(
        icon: TikumIcons.alert,
        title: message,
        action: TikumButton(
          label: 'Try again',
          variant: TikumButtonVariant.secondary,
          size: TikumButtonSize.medium,
          expand: false,
          onPressed: () => unawaited(more()),
        ),
      ),
      short: _errorRow(message),
    );
  }

  /// [state], or [short] in the strip that the keyboard leaves of a phone in
  /// landscape, where [state]'s icon and padding would push its text out of
  /// sight. Scrolls when it's still too tall.
  Widget fitted(Widget state, {required Widget short}) => LayoutBuilder(
    builder: (context, room) => SingleChildScrollView(
      child: room.maxHeight >= 140
          ? state
          : ConstrainedBox(
              constraints: BoxConstraints(minHeight: room.maxHeight),
              child: Center(
                child: Padding(padding: TikumInsets.horizontal, child: short),
              ),
            ),
    ),
  );
}

/// Search in a chat (chats.md § Search in a chat), over the chat: its
/// header opens into the search field, the results drop under it, and the
/// chat stays in view behind. From 2 characters, a short pause after typing,
/// the matching text messages newest first, more as the list nears its end;
/// the last search's stay, dimmed, until the new ones are in.
/// Tapping one pops with its id, so the chat scrolls to it.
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

  /// How far the results have dropped down.
  CurvedAnimation? _drop;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context)?.animation ?? kAlwaysCompleteAnimation;
    if (_drop?.parent == route) return;
    _drop?.dispose();
    _drop = CurvedAnimation(
      parent: route,
      curve: const Interval(0.2, 1, curve: TikumMotion.enter),
      reverseCurve: TikumMotion.exit.flipped,
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _drop?.dispose();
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
      final searching = q.length >= 2;
      restart(keep: searching);
      if (searching) unawaited(more());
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
    void open() => context.pop(m.id);
    return Semantics(
      button: true,
      label: '$who, $when: ${m.text}',
      onTap: open,
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('search-${m.id}'),
        onTap: open,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: TikumSpace.page,
            vertical: TikumSpace.md,
          ),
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
                  spacing: TikumSpace.xs,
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
    final Widget results;
    if (_q.length < 2) {
      results = const SizedBox(width: double.infinity);
    } else if (error != null && items.isEmpty) {
      results = errorState();
    } else if (items.isEmpty && done) {
      const title = 'No messages found';
      results = fitted(
        const TikumEmptyState(icon: TikumIcons.search, title: title),
        short: const Text(
          title,
          textAlign: TextAlign.center,
          style: TikumText.title16,
        ),
      );
    } else {
      results = NotificationListener<ScrollNotification>(
        onNotification: onScroll,
        child: ListView.builder(
          // As tall as its results, up to the room there is.
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: TikumSpace.sm),
          itemCount: items.length + (done ? 0 : 1),
          itemBuilder: (context, i) =>
              i < items.length ? _result(items[i]) : footer(),
        ),
      );
    }
    final animation =
        ModalRoute.of(context)?.animation ?? kAlwaysCompleteAnimation;
    final colors = context.colors;
    final right = MediaQuery.paddingOf(context).right;
    void close() => Navigator.of(context).maybePop();

    final header = TikumGrowClip(
      animation: animation,
      // Out of the ⋯ button it was chosen from.
      from: (size) =>
          Rect.fromLTWH(size.width - right - 48, size.height - 55, 44, 44),
      child: Material(
        color: colors.surface,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: colors.border)),
          ),
          child: SafeArea(
            bottom: false,
            // As tall as the chat header, and taller with large text.
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: TikumChatHeader.height,
              ),
              child: Padding(
                padding: const EdgeInsets.only(
                  left: TikumSpace.xs,
                  right: TikumSpace.page,
                ),
                child: Row(
                  children: [
                    Semantics(
                      button: true,
                      label: 'Close search',
                      excludeSemantics: true,
                      onTap: close,
                      child: InkWell(
                        onTap: close,
                        customBorder: const CircleBorder(),
                        child: const SizedBox.square(
                          dimension: 48,
                          child: Center(
                            child: TikumIcon(TikumIcons.chevronLeft),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: TikumSearchField(
                        hint: 'Search messages',
                        autofocus: true,
                        maxLength: 100,
                        onChanged: _onChanged,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return Scaffold(
      backgroundColor: const Color(0x00000000),
      body: Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              button: true,
              label: 'Close search',
              onTap: close,
              excludeSemantics: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: close,
                child: FadeTransition(
                  opacity: animation,
                  child: const ColoredBox(color: TikumColors.scrim),
                ),
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              Flexible(
                // Drops down with its results and folds up as it closes.
                child: SizeTransition(
                  sizeFactor: _drop!,
                  alignment: Alignment.topCenter,
                  child: Material(
                    color: colors.surface,
                    borderRadius: const BorderRadius.vertical(
                      bottom: Radius.circular(16),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: TikumAnimatedSize(
                      duration: TikumMotion.of(context, TikumMotion.medium),
                      curve: TikumMotion.enter,
                      alignment: Alignment.topCenter,
                      child: AnimatedOpacity(
                        opacity: stale ? 0.5 : 1,
                        duration: TikumMotion.fadeOf(
                          context,
                          TikumMotion.short,
                        ),
                        curve: TikumMotion.standard,
                        child: SafeArea(
                          top: false,
                          bottom: false,
                          child: results,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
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

  /// The viewer pages through one message's attachments: item [i]'s place
  /// among them. A message's items follow each other in the order sent
  /// (chats.md § GET /chats/{id}/media).
  int _indexOf(int i) {
    var first = i;
    while (first > 0 && items[first - 1].messageId == items[i].messageId) {
      first--;
    }
    return i - first;
  }

  Widget _tile(int i) {
    final item = items[i];
    final index = _indexOf(i);
    final a = item.attachment;
    final seconds = a.durationSeconds;
    final duration = a.isVideo && seconds != null
        ? durationLabel(seconds)
        : null;
    final from = '${item.sender.firstName}, ${shortDateLabel(item.sentAt)}';
    void open() =>
        context.push('/chat/${widget.chatId}/media/${item.messageId}/$index');
    return Semantics(
      button: true,
      label: a.isVideo
          ? 'Video${duration == null ? '' : ', $duration'}, from $from'
          : 'Photo from $from',
      onTap: open,
      excludeSemantics: true,
      child: GestureDetector(
        key: ValueKey('media-${a.id}'),
        onTap: open,
        child: TikumMediaThumb(
          imagePath: a.imagePath,
          isVideo: a.isVideo,
          durationLabel: duration,
          width: double.infinity,
          height: double.infinity,
          radius: 4,
          heroTag: a.isVideo ? null : chatMediaHeroTag(item.messageId, index),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context)?.animation ?? kAlwaysCompleteAnimation;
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
              padding: TikumInsets.page,
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 4,
                  crossAxisSpacing: 4,
                ),
                itemCount: items.length,
                itemBuilder: (context, i) => _tile(i),
              ),
            ),
            if (error != null) SliverToBoxAdapter(child: footer()),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: const TikumPageHeader(title: 'Media'),
      // The photos fly into the viewer, not to or from the chat under this
      // page, whose bubbles have the same tags.
      body: AnimatedBuilder(
        animation: route,
        child: body,
        builder: (context, child) =>
            HeroMode(enabled: route.status.isCompleted, child: child!),
      ),
    );
  }
}
