part of 'chat_widgets.dart';

// ---------------------------------------------------------------------------
// Chat message
// ---------------------------------------------------------------------------

/// Where my message is, shown as an icon after its time: a clock while it
/// goes out, ✓ once stored, ✓✓ once read, an alert when it wasn't sent.
enum TikumMessageStatus {
  pending('Sending', TikumIcons.clock),
  sent('Sent', TikumIcons.check),
  read('Read', TikumIcons.checkDouble),
  failed('Not sent', TikumIcons.alert);

  const TikumMessageStatus(this.label, this.icon);

  /// What screen readers announce.
  final String label;
  final TikumIcons icon;
}

/// One emoji: a pictograph with its variation selector and skin tone, or a
/// ZWJ sequence of them (👨‍👩‍👧).
// The analyzer's checker doesn't know Unicode property escapes; the VM does
// (chat_redesign_test covers it).
final _emojiCluster = RegExp(
  // ignore: valid_regexps
  r'\p{Extended_Pictographic}[\u{FE0F}\p{Emoji_Modifier}]*'
  r'(?:\u{200D}\p{Extended_Pictographic}[\u{FE0F}\p{Emoji_Modifier}]*)*',
  unicode: true,
);
final _whitespace = RegExp(r'\s+');

/// [text] is one to three emoji and nothing else (spaces aside): the
/// bubble shows them large, without a bubble.
bool isJumboEmoji(String text) {
  final t = text.replaceAll(_whitespace, '');
  if (t.isEmpty) return false;
  var at = 0;
  var count = 0;
  for (final m in _emojiCluster.allMatches(t)) {
    if (m.start != at || ++count > 3) return false;
    at = m.end;
  }
  return count > 0 && at == t.length;
}

/// A chat bubble's outline: radius 16, the corners that join the
/// neighbours of a run 6 on the sender's side, and on a run's first bubble
/// a WhatsApp-style 8x13 tail at the sender's top corner (that corner
/// square).
class TikumBubbleShape extends ShapeBorder {
  const TikumBubbleShape({
    required this.isMe,
    this.tail = false,
    this.joinedTop = false,
    this.joinedBottom = false,
  });

  final bool isMe;

  /// The run's first bubble.
  final bool tail;

  /// A bubble of the same run is above / below this one.
  final bool joinedTop, joinedBottom;

  static const double radius = 16;
  static const double joinedRadius = 6;
  static const double tailWidth = 8;
  static const double tailHeight = 13;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  ShapeBorder scale(double t) => this;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    const round = Radius.circular(radius);
    const joined = Radius.circular(joinedRadius);
    final senderTop = tail ? Radius.zero : (joinedTop ? joined : round);
    final senderBottom = joinedBottom ? joined : round;
    final body = Path()
      ..addRRect(
        isMe
            ? RRect.fromRectAndCorners(
                rect,
                topLeft: round,
                bottomLeft: round,
                topRight: senderTop,
                bottomRight: senderBottom,
              )
            : RRect.fromRectAndCorners(
                rect,
                topRight: round,
                bottomRight: round,
                topLeft: senderTop,
                bottomLeft: senderBottom,
              ),
      );
    if (!tail) return body;
    final top = rect.top;
    final Path point;
    if (isMe) {
      final x = rect.right;
      point = Path()
        ..moveTo(x - 0.5, top)
        ..lineTo(x + tailWidth - 0.5, top)
        ..quadraticBezierTo(x + 2, top + 2.5, x - 0.5, top + tailHeight)
        ..close();
    } else {
      final x = rect.left;
      point = Path()
        ..moveTo(x + 0.5, top)
        ..lineTo(x - tailWidth + 0.5, top)
        ..quadraticBezierTo(x - 2, top + 2.5, x + 0.5, top + tailHeight)
        ..close();
    }
    return Path.combine(PathOperation.union, body, point);
  }

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  bool operator ==(Object other) =>
      other is TikumBubbleShape &&
      other.isMe == isMe &&
      other.tail == tail &&
      other.joinedTop == joinedTop &&
      other.joinedBottom == joinedBottom;

  @override
  int get hashCode => Object.hash(isMe, tail, joinedTop, joinedBottom);
}

/// One message. Mine: an accent bubble on the right; others': a Surface
/// muted bubble on the left. Consecutive messages of one sender form a
/// run: only its [first] bubble has the tail (and, with [showAvatar] in
/// group and session chats, the 28px avatar and [senderName] in
/// [senderColor] inside the bubble); later ones keep the avatar's indent.
///
/// The [time] and my [status] icon sit inside the bubble at the bottom
/// right, the text wrapping around them. [pending] shows the bubble at 60%.
/// [onRetry] (a message that wasn't sent) adds an alert button beside it.
/// [media]: one item 232x180, two side by side 114x152, more as a 2-column
/// grid. Bubbles are at most 76% of the parent width. A text of one to
/// three emoji ([isJumboEmoji]) shows them large without a bubble.
///
/// With [onLinkTap], web addresses in [text] are underlined and open on a
/// tap ([TikumLinkText]). [linkPreview] (an invite link's ticket stub) sits
/// in the bubble above the text.
///
/// A reply shows its [quote] at the top of the bubble; [reactions] are one
/// chip over the bubble's bottom edge ([onReactionsTap]). [onAvatarTap]
/// makes others' avatar and name open their profile. [onReply] lets the
/// bubble be swiped right to reply. [highlighted] pulses an accent ring
/// (a quote jumped here).
class TikumChatBubble extends StatelessWidget {
  const TikumChatBubble({
    super.key,
    required this.isMe,
    this.senderName,
    this.senderColor,
    this.text,
    required this.time,
    this.status,
    this.statusLabel,
    this.pending = false,
    this.first = true,
    this.last = true,
    this.showAvatar = false,
    this.initials = '',
    this.avatarColor,
    this.photoUrl,
    this.media = const [],
    this.onMediaTap,
    this.onTap,
    this.onLongPress,
    this.onRetry,
    this.onReply,
    this.mediaHeroId,
    this.onLinkTap,
    this.linkPreview,
    this.quote,
    this.reactions = const [],
    this.onReactionsTap,
    this.onAvatarTap,
    this.avatarLabel,
    this.endedLine,
    this.highlighted = false,
    this.lift = 0,
    this.reactionHidden = false,
    this.reactionPop = false,
    this.semanticsLabel,
    this.semanticsActions,
    this.edited = false,
    this.forwarded = false,
    this.mentions = const [],
  });

  final bool isMe;

  /// Others' messages in group and session chats, on a run's first bubble.
  final String? senderName;

  /// [senderName]'s colour: their avatar colour, made to read as text.
  final Color? senderColor;
  final String? text;
  final String time;

  /// My messages; null on others'.
  final TikumMessageStatus? status;

  /// What the status announces instead of [TikumMessageStatus.label], e.g.
  /// "Read by 2".
  final String? statusLabel;

  /// My message before the server confirmed it: 60% opacity.
  final bool pending;

  /// The first and the last bubble of a run.
  final bool first, last;

  /// Group and session chats: others' messages have an avatar column.
  final bool showAvatar;
  final String initials;
  final Color? avatarColor;
  final String? photoUrl;
  final List<TikumMediaItem> media;
  final ValueChanged<int>? onMediaTap;
  final VoidCallback? onTap, onLongPress;

  /// A message that wasn't sent: the alert button beside it sends it again.
  final VoidCallback? onRetry;

  /// Swiping the bubble right replies to it.
  final VoidCallback? onReply;

  /// The message's id: its photos fly into the media viewer under
  /// [chatMediaHeroTag]. Null = no Hero (e.g. a pending message).
  final String? mediaHeroId;

  final ValueChanged<Uri>? onLinkTap;
  final Widget? linkPreview;

  /// The message this one replies to.
  final TikumQuote? quote;

  /// By emoji, as the screen orders them.
  final List<TikumReactionCount> reactions;
  final VoidCallback? onReactionsTap;

  /// Others' messages: opens the sender's profile (or a sheet for it).
  final VoidCallback? onAvatarTap;

  /// What the avatar announces, e.g. "Bima's profile".
  final String? avatarLabel;

  /// "Message unsent" or "Message removed by Tikum", in place of the text.
  final String? endedLine;

  /// Pulses an accent ring around the bubble twice when it turns true.
  final bool highlighted;

  /// The focus view's copy lifting (0 → 1): a soft shadow under the
  /// bubble.
  final double lift;

  /// The reaction chip waits unseen (an emoji is flying to it).
  final bool reactionHidden;

  /// The reaction chip pops in (0 → 1.18 → 1, 320 ms, enter) when this
  /// turns true, or fades in under reduced motion.
  final bool reactionPop;

  /// With a label the message is one node for screen readers: this label
  /// (sender, time, text, reactions, status), [semanticsActions] and a
  /// long press ([onLongPress]). The quote, photos, link preview, reaction
  /// chip and avatar stay their own nodes; the text only when it has
  /// links.
  final String? semanticsLabel;
  final Map<CustomSemanticsAction, VoidCallback>? semanticsActions;

  /// "Edited" before the time: the sender changed the text.
  final bool edited;

  /// A "Forwarded" line at the top of the bubble.
  final bool forwarded;

  /// Where the text mentions members: each is highlighted and opens
  /// [TikumMention.onTap].
  final List<TikumMention> mentions;

  static const double _mediaWidth = 232;
  static const _thumbRadius = BorderRadius.all(Radius.circular(12));

  /// The avatar (28) and the gap after it (8).
  static const double avatarIndent = 36;

  /// How far the reaction chip hangs below the bubble; the row keeps the
  /// space.
  static const double reactionOverhang = 17;

  bool get _hasText => text != null && text!.trim().isNotEmpty;

  /// One node for the whole message ([semanticsLabel]).
  bool get _ownSemantics => semanticsLabel != null;

  /// The text keeps its own node: its links can be opened.
  bool get _textHasLinks =>
      onLinkTap != null && _hasText && findLinks(text!).isNotEmpty;

  /// [child] left out of the semantics tree when the message is one node.
  Widget _quiet(Widget child, {bool keep = false}) =>
      ExcludeSemantics(excluding: _ownSemantics && !keep, child: child);

  bool get _jumbo =>
      endedLine == null &&
      !forwarded &&
      media.isEmpty &&
      quote == null &&
      linkPreview == null &&
      _hasText &&
      isJumboEmoji(text!);

  Widget _thumb(int index, double width, double height) {
    final item = media[index];
    final tap = onMediaTap == null ? null : () => onMediaTap!(index);
    return Semantics(
      container: true,
      button: tap != null,
      label: item.isVideo ? 'Video ${index + 1}' : 'Photo ${index + 1}',
      onTap: tap,
      onLongPress: onLongPress,
      excludeSemantics: true,
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            TikumMediaThumb(
              imagePath: item.imagePath,
              bytes: item.bytes,
              isVideo: item.isVideo,
              durationLabel: item.durationLabel,
              width: width,
              height: height,
              // The viewer plays videos in place of a still, so only
              // photos fly.
              heroTag: mediaHeroId == null || item.isVideo
                  ? null
                  : chatMediaHeroTag(mediaHeroId!, index),
            ),
            Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: _thumbRadius,
                onTap: tap,
                onLongPress: onLongPress,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mediaLayout(double width) {
    if (media.length == 1) {
      return _thumb(0, width, width * 180 / _mediaWidth);
    }
    final cell = (width - 4) / 2;
    if (media.length == 2) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _thumb(0, cell, cell * 152 / 114),
          const SizedBox(width: 4),
          _thumb(1, cell, cell * 152 / 114),
        ],
      );
    }
    final rows = <Widget>[];
    for (var i = 0; i < media.length; i += 2) {
      if (i + 1 < media.length) {
        rows.add(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _thumb(i, cell, cell),
              const SizedBox(width: 4),
              _thumb(i + 1, cell, cell),
            ],
          ),
        );
      } else {
        rows.add(_thumb(i, width, cell));
      }
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: rows,
    );
  }

  Widget _meta(_MetaLook look) => _BubbleMeta(
    time: time,
    isMe: isMe,
    status: isMe ? status : null,
    statusLabel: statusLabel,
    edited: edited,
    look: look,
  );

  /// "Forwarded" with its icon, muted and italic, at the top of the bubble.
  Widget _forwardedLine(BuildContext context) {
    final muted = isMe
        ? _mutedOnAccent(context.colors)
        : context.colors.inkMuted;
    return _quiet(
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TikumIcon(TikumIcons.forward, size: 13, color: muted),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              'Forwarded',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TikumText.body12.copyWith(
                fontStyle: FontStyle.italic,
                color: muted,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The sender's first name at the top of the bubble.
  Widget? _name(BuildContext context) {
    final name = senderName;
    if (name == null || isMe) return null;
    final label = Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TikumText.body12SemiBold.copyWith(
        fontSize: 12.5,
        color: _nameColor(context, senderColor ?? context.colors.accent),
      ),
    );
    final open = onAvatarTap;
    if (open == null) return _quiet(label);
    // The avatar announces the person already.
    return ExcludeSemantics(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: open,
        child: label,
      ),
    );
  }

  /// The text (or [endedLine]) with the time and status after it.
  Widget _flowText(BuildContext context, Color ink) {
    final style = TikumText.body14.copyWith(color: ink);
    final Widget body;
    if (endedLine case final line?) {
      final muted = isMe
          ? _mutedOnAccent(context.colors)
          : context.colors.inkMuted;
      body = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TikumIcon(TikumIcons.ban, size: 14, color: muted),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              line,
              style: style.copyWith(fontStyle: FontStyle.italic, color: muted),
            ),
          ),
        ],
      );
    } else {
      body = TikumLinkText(
        text ?? '',
        style: style,
        onTap: onLinkTap,
        linkColor: isMe ? context.colors.onAccent : context.colors.accent,
        mentions: mentions,
        mentionColor: isMe ? context.colors.onAccent : context.colors.accent,
      );
    }
    return _MetaFlow(
      text: _quiet(body, keep: endedLine == null && _textHasLinks),
      meta: _quiet(_meta(_MetaLook.bubble)),
    );
  }

  Widget _body(BuildContext context, double maxWidth, ShapeBorder shape) {
    final colors = context.colors;
    final fill = isMe ? colors.accent : colors.surfaceMuted;
    final ink = isMe ? colors.onAccent : colors.ink;
    final quoted = quote;
    final name = _name(context);
    final preview = linkPreview;

    final Widget inner;
    if (media.isEmpty) {
      final hasTop =
          name != null || forwarded || preview != null || quoted != null;
      final blocks = <Widget>[
        if (name != null)
          Padding(padding: const EdgeInsets.fromLTRB(6, 2, 5, 3), child: name),
        if (forwarded)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 2, 5, 3),
            child: _forwardedLine(context),
          ),
        if (preview != null)
          Padding(padding: const EdgeInsets.only(bottom: 6), child: preview),
        if (quoted != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: _QuoteBox(quote: quoted, onAccent: isMe),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(6, hasTop ? 0 : 2, 5, 0),
          child: _flowText(context, ink),
        ),
      ];
      inner = ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 7),
          child: blocks.length == 1
              ? blocks.single
              // As wide as the widest part.
              : IntrinsicWidth(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: blocks,
                  ),
                ),
        ),
      );
    } else {
      final mediaWidth = math.max(0.0, math.min(_mediaWidth, maxWidth - 8));
      final grid = _mediaLayout(mediaWidth);
      inner = SizedBox(
        width: mediaWidth + 8,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (name != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 5, 4),
                  child: name,
                ),
              if (forwarded)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 5, 4),
                  child: _forwardedLine(context),
                ),
              if (quoted != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: _QuoteBox(quote: quoted, onAccent: isMe),
                ),
              if (_hasText || endedLine != null)
                grid
              else
                // No caption: the time sits on the photo.
                Stack(
                  children: [
                    grid,
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: _quiet(_meta(_MetaLook.overlay)),
                    ),
                  ],
                ),
              if (_hasText || endedLine != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 6, 5, 3),
                  child: _flowText(context, ink),
                ),
            ],
          ),
        ),
      );
    }

    return Material(
      color: fill,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        customBorder: shape,
        excludeFromSemantics: _ownSemantics,
        onTap: onTap,
        onLongPress: onLongPress,
        child: inner,
      ),
    );
  }

  /// One to three emoji, large, with the time in a pill under them.
  Widget _jumboBody() {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        excludeFromSemantics: _ownSemantics,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: isMe
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            _quiet(
              Text(text!, style: const TextStyle(fontSize: 40, height: 1.15)),
            ),
            const SizedBox(height: 2),
            _quiet(_meta(_MetaLook.pill)),
          ],
        ),
      ),
    );
  }

  /// The bubble with its pulse, its pending fade, its reaction chip and the
  /// swipe to reply.
  Widget _bubble(BuildContext context, double maxWidth) {
    final jumbo = _jumbo;
    final ShapeBorder shape = jumbo
        ? const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          )
        : TikumBubbleShape(
            isMe: isMe,
            tail: first,
            joinedTop: !first,
            joinedBottom: !last,
          );
    Widget bubble = jumbo ? _jumboBody() : _body(context, maxWidth, shape);
    bubble = _PulseRing(active: highlighted, shape: shape, child: bubble);
    bubble = AnimatedOpacity(
      opacity: pending ? 0.6 : 1,
      duration: TikumMotion.fadeOf(context, TikumMotion.short),
      curve: TikumMotion.enter,
      child: bubble,
    );
    if (!jumbo) {
      // The focus view's lift; nothing in the list.
      bubble = DecoratedBox(
        decoration: ShapeDecoration(
          shape: shape,
          shadows: lift <= 0
              ? const []
              : [
                  BoxShadow(
                    color: _black.withValues(alpha: 0.35 * lift),
                    blurRadius: 22 * lift,
                    offset: Offset(0, 10 * lift),
                  ),
                ],
        ),
        child: bubble,
      );
    }
    if (reactions.isNotEmpty) {
      bubble = Stack(
        clipBehavior: Clip.none,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: reactionOverhang),
            child: bubble,
          ),
          // The chip's 48px tap box reaches up over the bubble's edge.
          Positioned(
            bottom: 0,
            left: isMe ? null : 2,
            right: isMe ? 2 : null,
            child: _ChipPop(
              hidden: reactionHidden,
              pop: reactionPop,
              child: TikumReactionChip(
                reactions: reactions,
                onTap: onReactionsTap,
              ),
            ),
          ),
        ],
      );
    }
    return TikumSwipeToReply(onReply: onReply, child: bubble);
  }

  Widget _avatar() {
    Widget avatar = TikumAvatar(
      initials,
      size: 28,
      color: avatarColor,
      photoUrl: photoUrl,
    );
    final open = onAvatarTap;
    if (open == null) return ExcludeSemantics(child: avatar);
    avatar = Semantics(
      container: true,
      button: true,
      label: avatarLabel ?? 'Profile',
      onTap: open,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: open,
        child: avatar,
      ),
    );
    return avatar;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : 412.0;
        final retry = isMe && onRetry != null;
        final indent = !isMe && showAvatar ? avatarIndent : 0.0;
        final available = width - indent - (retry ? 48 : 0);
        final maxBubble = math.max(0.0, math.min(width * 0.76, available));
        final bubble = _bubble(context, maxBubble);

        final Widget row;
        if (isMe) {
          row = Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (retry) _RetryButton(onTap: onRetry!),
              Flexible(child: bubble),
            ],
          );
        } else {
          row = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (showAvatar) ...[
                if (first) _avatar() else const SizedBox(width: 28),
                const SizedBox(width: 8),
              ],
              Flexible(child: bubble),
            ],
          );
        }
        if (!_ownSemantics) return row;
        return Semantics(
          container: true,
          explicitChildNodes: true,
          label: semanticsLabel,
          onLongPress: onLongPress,
          customSemanticsActions: semanticsActions,
          child: row,
        );
      },
    );
  }
}

/// The 48x48 alert beside a message that wasn't sent: sends it again.
class _RetryButton extends StatelessWidget {
  const _RetryButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      label: 'Not sent. Send again',
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: TikumIcon(
              TikumIcons.alert,
              size: 21,
              color: context.colors.alertText,
            ),
          ),
        ),
      ),
    );
  }
}

/// The reaction chip arriving: unseen while [hidden] (an emoji flies to
/// it), then popping 0 → 1.18 → 1 (320 ms, enter) when [pop] turns true or
/// it is built with [pop]; a 100 ms fade under reduced motion.
class _ChipPop extends StatefulWidget {
  const _ChipPop({
    required this.hidden,
    required this.pop,
    required this.child,
  });

  final bool hidden, pop;
  final Widget child;

  @override
  State<_ChipPop> createState() => _ChipPopState();
}

class _ChipPopState extends State<_ChipPop>
    with SingleTickerProviderStateMixin {
  static final _scale = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0, end: 1.18), weight: 60),
    TweenSequenceItem(tween: Tween(begin: 1.18, end: 1), weight: 40),
  ]);

  late final AnimationController _pop = AnimationController(
    vsync: this,
    value: widget.pop ? 0 : 1,
  );
  bool _reduced = false;
  bool _pending = false;

  @override
  void initState() {
    super.initState();
    _pending = widget.pop;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = TikumMotion.reduced(context);
    if (_pending) {
      _pending = false;
      _start();
    }
  }

  @override
  void didUpdateWidget(_ChipPop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pop && !oldWidget.pop) _start();
  }

  void _start() {
    _pop.duration = TikumMotion.fadeOf(context, TikumMotion.reactionPop);
    _pop.forward(from: 0);
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.hidden) return Opacity(opacity: 0, child: widget.child);
    return AnimatedBuilder(
      animation: _pop,
      child: widget.child,
      builder: (context, child) {
        final v = _pop.value;
        if (v >= 1) return child!;
        if (_reduced) return Opacity(opacity: v, child: child);
        // Around the chip's middle, 12 px above the tap box's bottom.
        return Transform.scale(
          scale: _scale.transform(TikumMotion.enter.transform(v)),
          alignment: const Alignment(0, 0.5),
          child: child,
        );
      },
    );
  }
}

/// An accent ring around the bubble that pulses twice when [active] turns
/// true (a quote jumped here); under reduced motion it stands still for as
/// long as [active] is.
class _PulseRing extends StatefulWidget {
  const _PulseRing({
    required this.active,
    required this.shape,
    required this.child,
  });

  final bool active;
  final ShapeBorder shape;
  final Widget child;

  @override
  State<_PulseRing> createState() => _PulseRingState();
}

class _PulseRingState extends State<_PulseRing>
    with SingleTickerProviderStateMixin {
  static final _ring = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0, end: 1), weight: 25),
    TweenSequenceItem(tween: Tween(begin: 1, end: 0.15), weight: 22),
    TweenSequenceItem(tween: Tween(begin: 0.15, end: 1), weight: 23),
    TweenSequenceItem(tween: Tween(begin: 1, end: 0), weight: 30),
  ]);

  late final AnimationController _pulse = AnimationController(vsync: this);

  @override
  void initState() {
    super.initState();
    if (widget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _start();
      });
    }
  }

  @override
  void didUpdateWidget(_PulseRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _start();
  }

  void _start() {
    if (TikumMotion.reduced(context)) return;
    _pulse.duration = TikumMotion.highlight;
    _pulse.forward(from: 0);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = TikumMotion.reduced(context) && widget.active;
    return AnimatedBuilder(
      animation: _pulse,
      child: widget.child,
      builder: (context, child) {
        final v = still ? 1.0 : _ring.transform(_pulse.value);
        return DecoratedBox(
          decoration: ShapeDecoration(
            shape: widget.shape,
            shadows: v <= 0
                ? const []
                : [
                    BoxShadow(
                      color: context.colors.accent.withValues(alpha: 0.75 * v),
                      spreadRadius: 3 * v,
                    ),
                  ],
          ),
          child: child,
        );
      },
    );
  }
}

/// How the time and status are drawn.
enum _MetaLook {
  /// Inside a bubble.
  bubble,

  /// Under jumbo emoji, in a Surface muted pill.
  pill,

  /// On a photo without a caption, in a dark pill.
  overlay,
}

/// "19:02 ✓✓": Roboto Mono 11 and a 16px status icon.
class _BubbleMeta extends StatelessWidget {
  const _BubbleMeta({
    required this.time,
    required this.isMe,
    this.status,
    this.statusLabel,
    this.edited = false,
    this.look = _MetaLook.bubble,
  });

  final String time;
  final bool isMe;
  final TikumMessageStatus? status;
  final String? statusLabel;

  /// "Edited" before the time.
  final bool edited;
  final _MetaLook look;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Color color;
    Color readColor;
    Color? fill;
    switch (look) {
      case _MetaLook.bubble:
        color = isMe ? _mutedOnAccent(colors) : colors.inkMuted;
        readColor = isMe ? colors.readTickOnAccent : colors.accent;
      case _MetaLook.pill:
        color = colors.inkMuted;
        readColor = colors.accent;
        fill = colors.surfaceMuted;
      case _MetaLook.overlay:
        color = _white;
        readColor = TikumColors.readTick;
        fill = _black55;
    }
    final s = status;
    Widget meta = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (edited) ...[
          Text(
            'Edited',
            maxLines: 1,
            style: TikumText.body12.copyWith(
              fontSize: 11,
              color: color,
              height: 1.3,
            ),
          ),
          const SizedBox(width: 4),
        ],
        Text(
          time,
          maxLines: 1,
          style: TikumText.mono11.copyWith(color: color, height: 1.3),
        ),
        if (s != null) ...[
          const SizedBox(width: 3),
          Semantics(
            container: true,
            liveRegion: s == TikumMessageStatus.pending,
            label: statusLabel ?? s.label,
            excludeSemantics: true,
            child: _StatusIcon(status: s, color: color, readColor: readColor),
          ),
        ],
      ],
    );
    if (fill != null) {
      meta = DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          borderRadius: const BorderRadius.all(Radius.circular(8)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: meta,
        ),
      );
    }
    return meta;
  }
}

/// The status icon; a change pops the new one in (clock → ✓), and ✓✓
/// fades in with the read colour. A crossfade under reduced motion.
class _StatusIcon extends StatelessWidget {
  const _StatusIcon({
    required this.status,
    required this.color,
    required this.readColor,
  });

  final TikumMessageStatus status;
  final Color color, readColor;

  @override
  Widget build(BuildContext context) {
    final reduced = TikumMotion.reduced(context);
    return AnimatedSwitcher(
      duration: TikumMotion.fadeOf(context, TikumMotion.short),
      reverseDuration: TikumMotion.exitOf(context, TikumMotion.short),
      switchInCurve: TikumMotion.fade,
      switchOutCurve: TikumMotion.fadeAway,
      transitionBuilder: (child, animation) {
        final fade = FadeTransition(opacity: animation, child: child);
        if (reduced || child.key == const ValueKey(TikumMessageStatus.read)) {
          return fade;
        }
        return ScaleTransition(
          scale: Tween<double>(
            begin: 0.5,
            end: 1,
          ).chain(CurveTween(curve: TikumMotion.enter)).animate(animation),
          child: fade,
        );
      },
      child: KeyedSubtree(
        key: ValueKey(status),
        child: TikumIcon(
          status.icon,
          size: 16,
          color: status == TikumMessageStatus.read ? readColor : color,
        ),
      ),
    );
  }
}

/// Lays [text] out with [meta] at its bottom right: on the text's last line
/// when there is room after it, else on a line of its own, as WhatsApp
/// does. The text stays one plain [Text] (no spacer in it).
class _MetaFlow extends MultiChildRenderObjectWidget {
  _MetaFlow({required Widget text, required Widget meta})
    : super(children: [text, meta]);

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMetaFlow();
}

class _MetaFlowParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderMetaFlow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _MetaFlowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _MetaFlowParentData> {
  /// Between the end of the text and the time.
  static const double _gap = 6;

  RenderBox get _text => firstChild!;
  RenderBox get _meta => lastChild!;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _MetaFlowParentData) {
      child.parentData = _MetaFlowParentData();
    }
  }

  @override
  double computeMinIntrinsicWidth(double height) => math.max(
    _text.getMinIntrinsicWidth(height),
    _meta.getMaxIntrinsicWidth(height),
  );

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _text.getMaxIntrinsicWidth(height) +
      _gap +
      _meta.getMaxIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) =>
      _text.getMinIntrinsicHeight(width) + _meta.getMinIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _text.getMaxIntrinsicHeight(width) + _meta.getMaxIntrinsicHeight(width);

  /// The most it can take: the time on a line of its own.
  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final inner = BoxConstraints(maxWidth: constraints.maxWidth);
    final t = _text.getDryLayout(inner);
    final m = _meta.getDryLayout(inner);
    return constraints.constrain(
      Size(math.max(t.width, m.width), t.height + m.height),
    );
  }

  @override
  void performLayout() {
    final inner = BoxConstraints(maxWidth: constraints.maxWidth);
    _meta.layout(inner, parentUsesSize: true);
    _text.layout(inner, parentUsesSize: true);
    final t = _text.size;
    final m = _meta.size;
    final end = _lastLineEnd();
    final double width;
    final double height;
    if (end != null && end + _gap + m.width <= constraints.maxWidth) {
      width = math.max(t.width, end + _gap + m.width);
      height = math.max(t.height, m.height);
    } else {
      width = math.max(t.width, m.width);
      height = t.height + m.height;
    }
    size = constraints.constrain(Size(width, height));
    (_text.parentData! as _MetaFlowParentData).offset = Offset.zero;
    (_meta.parentData! as _MetaFlowParentData).offset = Offset(
      size.width - m.width,
      size.height - m.height,
    );
  }

  /// Where the text's last line ends, from this box's left edge; null when
  /// the text has no paragraph.
  double? _lastLineEnd() {
    final paragraph = _paragraphIn(_text);
    if (paragraph == null) return null;
    final length = paragraph.text.toPlainText().length;
    final caret = paragraph.getOffsetForCaret(
      TextPosition(offset: length),
      Rect.zero,
    );
    if (identical(paragraph, _text)) return caret.dx;
    return MatrixUtils.transformPoint(
      paragraph.getTransformTo(_text),
      caret,
    ).dx;
  }

  static RenderParagraph? _paragraphIn(RenderObject node) {
    if (node is RenderParagraph) return node;
    RenderParagraph? found;
    node.visitChildren((child) => found ??= _paragraphIn(child));
    return found;
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      defaultComputeDistanceToFirstActualBaseline(baseline);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}

// ---------------------------------------------------------------------------
// Replies and reactions
// ---------------------------------------------------------------------------

/// The quoted message of a reply: who wrote it and its text ("Photo",
/// "Message unsent", "Message removed by Tikum"). [onTap] jumps to it.
class TikumQuote {
  const TikumQuote({
    required this.name,
    required this.text,
    this.color,
    this.onTap,
  });

  /// "Bima", or "You" for my own message.
  final String name;
  final String text;

  /// The name's colour: the sender's avatar colour (made to read as text),
  /// the palette's accent for "You". Null = accent.
  final Color? color;
  final VoidCallback? onTap;
}

/// A mention in a message's text (chats.md § Mentions): the characters
/// [start] to [end] are highlighted, and a tap on them runs [onTap] (the
/// member's profile).
class TikumMention {
  const TikumMention({required this.start, required this.end, this.onTap});

  final int start, end;
  final VoidCallback? onTap;
}

/// One emoji on a message: how many chose it, and whether I did.
class TikumReactionCount {
  const TikumReactionCount(this.emoji, this.count, {this.mine = false});

  final String emoji;
  final int count;
  final bool mine;
}

/// [TikumQuote] in a bubble: a tinted block with the name in its colour
/// and up to two lines of the text. No side bar.
class _QuoteBox extends StatelessWidget {
  const _QuoteBox({required this.quote, required this.onAccent});

  final TikumQuote quote;

  /// In my (accent) bubble.
  final bool onAccent;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final fill = onAccent
        ? colors.onAccent.withValues(alpha: 0.12)
        : _quoteTint(Theme.of(context).brightness);
    final nameColor = onAccent
        ? colors.onAccent
        : _nameColor(context, quote.color ?? colors.accent);
    // Anything fainter doesn't read on the tinted accent (4.5:1).
    final textColor = onAccent
        ? colors.onAccent
        : colors.ink.withValues(alpha: 0.78);
    final style = TikumText.body12.copyWith(fontSize: 12.5);
    final tap = quote.onTap;
    return Semantics(
      container: true,
      button: tap != null,
      label: 'Reply to ${quote.name}: ${quote.text}',
      onTap: tap,
      excludeSemantics: true,
      // A long press still reaches the bubble's focus view.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: fill,
            borderRadius: const BorderRadius.all(Radius.circular(11)),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(9, 6, 9, 7),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  quote.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style.copyWith(
                    fontWeight: FontWeight.w600,
                    color: nameColor,
                  ),
                ),
                Text(
                  quote.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: style.copyWith(color: textColor),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The reactions on a bubble: one 24px chip over its bottom edge (Surface,
/// a 2px canvas ring), the emoji then the total when it's over one. A 48px
/// tall tap box: who reacted.
class TikumReactionChip extends StatelessWidget {
  const TikumReactionChip({super.key, required this.reactions, this.onTap});

  final List<TikumReactionCount> reactions;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final total = reactions.fold<int>(0, (n, r) => n + r.count);
    final label = [for (final r in reactions) '${r.emoji} ${r.count}']
        .join(', ');
    return Semantics(
      container: true,
      button: onTap != null,
      label: 'Reactions: $label',
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: 48,
            minHeight: 48,
            maxHeight: 48,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Align(
              alignment: Alignment.bottomCenter,
              widthFactor: 1,
              child: Container(
                // Taller with large text.
                constraints: const BoxConstraints(minHeight: 24),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  color: colors.surface,
                  border: Border.all(color: colors.canvas, width: 2),
                  borderRadius: const BorderRadius.all(Radius.circular(12)),
                  boxShadow: [
                    BoxShadow(
                      color: _black.withValues(alpha: 0.22),
                      blurRadius: 3,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 1,
                  children: [
                    for (final r in reactions)
                      Text(
                        r.emoji,
                        style: const TextStyle(fontSize: 13, height: 1),
                      ),
                    if (total > 1)
                      Padding(
                        padding: const EdgeInsets.only(left: 3),
                        child: Text(
                          '$total',
                          style: TikumText.mono11.copyWith(
                            fontWeight: FontWeight.w500,
                            height: 1,
                            color: colors.inkMuted,
                          ),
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
  }
}

/// Swipe a bubble right to reply. It follows the finger 1:1 to [trigger],
/// then resists (x0.35) up to [max]; the reply icon trails just left of the
/// bubble at half the drag, and at [trigger] it fills with accent, pops and
/// ticks a haptic. Let go past it to reply; the bubble springs back.
/// Without [onReply] it doesn't move, and the tree stays the same, so a
/// bubble keeps its state when replying becomes possible (the outbox's
/// copy giving way to the stored one).
class TikumSwipeToReply extends StatefulWidget {
  const TikumSwipeToReply({super.key, required this.child, this.onReply});

  final Widget child;
  final VoidCallback? onReply;

  static const double trigger = 56;
  static const double max = 84;
  static const double _resistance = 0.35;

  /// Where the bubble is for a finger [drag] px to the right.
  static double follow(double drag) {
    if (drag <= 0) return 0;
    if (drag <= trigger) return drag;
    return math.min(max, trigger + (drag - trigger) * _resistance);
  }

  /// How far a finger has to have gone for the bubble to be at [dx]: the
  /// inverse of [follow], so a finger catching it mid-flight holds it there.
  static double dragFor(double dx) {
    if (dx <= trigger) return math.max(0, dx);
    return trigger + (dx - trigger) / _resistance;
  }

  /// How fast the bubble moves for a finger moving at [speed] after
  /// [drag] px: 1:1 up to [trigger], slowed by the resistance past it.
  static double speedAt(double drag, double speed) =>
      drag > trigger ? speed * _resistance : speed;

  @override
  State<TikumSwipeToReply> createState() => _TikumSwipeToReplyState();
}

class _TikumSwipeToReplyState extends State<TikumSwipeToReply>
    with SingleTickerProviderStateMixin {
  late final AnimationController _dx = AnimationController(
    vsync: this,
    upperBound: TikumSwipeToReply.max,
  );

  /// How far the finger has gone.
  double _drag = 0;
  bool _armed = false;

  @override
  void dispose() {
    _dx.dispose();
    super.dispose();
  }

  /// A finger lands: it catches a bubble still springing back. If it
  /// doesn't become a swipe, the cancel lets the bubble go again.
  void _down(DragDownDetails _) => _dx.stop();

  void _start(DragStartDetails _) {
    _dx.stop();
    _drag = TikumSwipeToReply.dragFor(_dx.value);
  }

  void _update(DragUpdateDetails details) {
    _drag = math.max(0, _drag + details.delta.dx);
    _dx.value = TikumSwipeToReply.follow(_drag);
    final armed = _dx.value >= TikumSwipeToReply.trigger;
    if (armed != _armed) {
      if (armed) TikumHaptics.tick();
      setState(() => _armed = armed);
    }
  }

  /// The pointer was cancelled (the system took it): the drag that ends
  /// with it doesn't reply.
  bool _pointerCancelled = false;

  void _end([DragEndDetails? details]) {
    if (_pointerCancelled) {
      _cancel();
      return;
    }
    if (_armed) widget.onReply?.call();
    // The bubble leaves the finger at the speed it was moving.
    final speed = TikumSwipeToReply.speedAt(
      _drag,
      details?.velocity.pixelsPerSecond.dx ?? 0,
    );
    _drag = 0;
    if (_armed) setState(() => _armed = false);
    _springBack(speed);
  }

  /// A cancelled gesture: back to rest without replying.
  void _cancel() {
    _drag = 0;
    if (_armed) setState(() => _armed = false);
    _springBack();
  }

  void _springBack([double velocity = 0]) =>
      TikumMotion.springTo(context, _dx, 0, velocity: velocity);

  @override
  void didUpdateWidget(TikumSwipeToReply oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onReply == null) {
      _armed = false;
      _drag = 0;
      if (_dx.value != 0) _dx.value = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onReply != null;
    // Reply is in the focus view and the message's screen-reader actions.
    // A drag already under way still "ends" when its pointer is cancelled;
    // the listener sees the cancel first, so that end doesn't reply.
    return Listener(
      onPointerDown: (_) => _pointerCancelled = false,
      onPointerCancel: (_) => _pointerCancelled = true,
      child: GestureDetector(
        excludeFromSemantics: true,
        onHorizontalDragDown: enabled ? _down : null,
        onHorizontalDragStart: enabled ? _start : null,
        onHorizontalDragUpdate: enabled ? _update : null,
        onHorizontalDragEnd: enabled ? _end : null,
        onHorizontalDragCancel: enabled ? _cancel : null,
        child: AnimatedBuilder(
          animation: _dx,
          child: widget.child,
          builder: (context, child) {
            final dx = _dx.value;
            final shown = (dx / TikumSwipeToReply.trigger).clamp(0.0, 1.0);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Transform.translate(offset: Offset(dx, 0), child: child),
                // Centred in the gap the bubble leaves behind.
                Positioned(
                  left: dx / 2 - 15,
                  top: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: ExcludeSemantics(
                      child: Center(
                        child: Opacity(
                          opacity: shown,
                          child: Transform.scale(
                            scale: 0.6 + 0.4 * shown,
                            child: _ReplyIcon(armed: _armed),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The 30px reply circle of a swipe: Surface muted, accent once armed.
class _ReplyIcon extends StatelessWidget {
  const _ReplyIcon({required this.armed});

  final bool armed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AnimatedContainer(
      duration: TikumMotion.fadeOf(context, TikumMotion.short),
      curve: TikumMotion.standard,
      width: 30,
      height: 30,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: armed ? colors.accent : colors.surfaceMuted,
      ),
      child: TweenAnimationBuilder<double>(
        key: ValueKey(armed),
        tween: Tween(begin: armed ? 0.5 : 1, end: 1),
        duration: TikumMotion.of(context, TikumMotion.short),
        curve: TikumMotion.enter,
        builder: (context, scale, child) =>
            Transform.scale(scale: scale, child: child),
        child: TikumIcon(
          TikumIcons.reply,
          size: 16,
          color: armed ? colors.onAccent : colors.ink,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Message list parts
// ---------------------------------------------------------------------------

/// Which way a new message comes in.
enum TikumEntrance {
  /// Mine: rises 22 px and grows from 94% from its bottom right.
  mine,

  /// Someone else's: slides 14 px in from the left.
  theirs,

  /// A system line or a label: rises 8 px.
  other,
}

/// Brings a message that wasn't on screen when the chat opened in (medium,
/// enter) once, on first build; a fade of at most 100 ms under reduced
/// motion.
class TikumMessageEntrance extends StatelessWidget {
  const TikumMessageEntrance({
    super.key,
    required this.from,
    required this.child,
  });

  final TikumEntrance from;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduced = TikumMotion.reduced(context);
    return TweenAnimationBuilder<double>(
      // Only a change of `end` replays it, so rebuilds don't.
      tween: Tween(begin: 0, end: 1),
      duration: TikumMotion.fadeOf(context, TikumMotion.medium),
      curve: TikumMotion.fade,
      child: child,
      builder: (context, t, child) {
        var moved = child!;
        if (!reduced) {
          final rest = 1 - TikumMotion.enter.transform(t);
          moved = switch (from) {
            TikumEntrance.mine => Transform.translate(
              offset: Offset(0, 22 * rest),
              child: Transform.scale(
                scale: 1 - 0.06 * rest,
                alignment: Alignment.bottomRight,
                child: moved,
              ),
            ),
            TikumEntrance.theirs => Transform.translate(
              offset: Offset(-14 * rest, 0),
              child: moved,
            ),
            TikumEntrance.other => Transform.translate(
              offset: Offset(0, 8 * rest),
              child: moved,
            ),
          };
        }
        return Opacity(opacity: t, child: moved);
      },
    );
  }
}

/// Day chip ("Yesterday", "Today", "Wed 19 Nov"): Surface, Roboto Mono 11,
/// radius 8, a small shadow. [floating]: the copy over the top of the list
/// while it scrolls, on a blurred, 88% Surface backing.
class TikumChatDay extends StatelessWidget {
  const TikumChatDay(this.label, {super.key, this.floating = false});

  final String label;
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: _mono11Muted(context).copyWith(height: 1.4),
      ),
    );
    const radius = BorderRadius.all(Radius.circular(8));
    final shadow = [
      BoxShadow(
        color: _black.withValues(alpha: 0.2),
        blurRadius: 8,
        offset: const Offset(0, 2),
      ),
    ];
    if (floating) {
      return Center(
        child: DecoratedBox(
          decoration: BoxDecoration(borderRadius: radius, boxShadow: shadow),
          child: ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8),
              child: ColoredBox(
                color: colors.surface.withValues(alpha: 0.88),
                child: text,
              ),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 14, 0, 8),
      child: Center(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: radius,
            boxShadow: shadow,
          ),
          child: text,
        ),
      ),
    );
  }
}

/// "3 unread messages": a full-width Surface band before the first message
/// that arrived since I last read the chat.
class TikumUnreadDivider extends StatelessWidget {
  const TikumUnreadDivider(this.count, {super.key});

  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: ColoredBox(
        color: colors.surface,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Text(
            count == 1 ? '1 unread message' : '$count unread messages',
            textAlign: TextAlign.center,
            style: TikumText.body12SemiBold.copyWith(color: colors.accent),
          ),
        ),
      ),
    );
  }
}

/// The round "scroll to latest" button at the bottom right of the list:
/// 44px Surface with a chevron and a shadow, in a 48px tap box, with an
/// accent badge counting messages that arrived meanwhile. It rises 8 px
/// and fades in (short, enter); hidden, it takes no taps and isn't
/// announced.
class TikumJumpToLatest extends StatelessWidget {
  const TikumJumpToLatest({
    super.key,
    required this.visible,
    this.count = 0,
    this.onTap,
  });

  final bool visible;
  final int count;
  final VoidCallback? onTap;

  /// On the button's fade.
  static const fadeKey = ValueKey('chat-jump-to-latest');

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final curve = visible ? TikumMotion.enter : TikumMotion.exit;
    final label = count > 0
        ? 'Scroll to latest, $count new'
        : 'Scroll to latest';
    return IgnorePointer(
      ignoring: !visible,
      child: ExcludeSemantics(
        excluding: !visible,
        child: AnimatedOpacity(
          key: fadeKey,
          opacity: visible ? 1 : 0,
          duration: TikumMotion.fadeOf(context, TikumMotion.short),
          curve: visible ? TikumMotion.fade : TikumMotion.exit,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: visible ? 0 : 8),
            duration: TikumMotion.of(context, TikumMotion.short),
            curve: curve,
            builder: (context, dy, child) =>
                Transform.translate(offset: Offset(0, dy), child: child),
            child: Semantics(
              button: true,
              label: label,
              onTap: onTap,
              excludeSemantics: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Center(
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: colors.surface,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: _black.withValues(alpha: 0.28),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: const TikumIcon(
                            TikumIcons.chevronDown,
                            size: 20,
                          ),
                        ),
                        if (count > 0)
                          Positioned(
                            top: -5,
                            right: -5,
                            child: Container(
                              constraints: const BoxConstraints(minWidth: 18),
                              height: 18,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: context.colors.accent,
                                borderRadius: const BorderRadius.all(
                                  Radius.circular(9),
                                ),
                              ),
                              child: Text(
                                count > 99 ? '99+' : '$count',
                                style: TikumText.body11Bold.copyWith(
                                  fontWeight: FontWeight.w600,
                                  height: 1,
                                  color: context.colors.onAccent,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The chat's wallpaper behind [child]: a 184x184 tile of twelve app icons,
/// turned and at 80%, in the palette's ink at 6%, repeated. The tile is
/// recorded once per colour (so it follows light and dark mode); until it
/// is ready nothing is drawn.
class TikumChatWallpaper extends StatefulWidget {
  const TikumChatWallpaper({super.key, required this.child});

  final Widget child;

  static const double tileSize = 184;

  @override
  State<TikumChatWallpaper> createState() => _TikumChatWallpaperState();
}

class _TikumChatWallpaperState extends State<TikumChatWallpaper> {
  static const _icons = [
    TikumIcons.ticket,
    TikumIcons.calendar,
    TikumIcons.chat,
    TikumIcons.star,
    TikumIcons.pin,
    TikumIcons.sessions,
    TikumIcons.discover,
    TikumIcons.tag,
    TikumIcons.coins,
    TikumIcons.users,
    TikumIcons.search,
    TikumIcons.camera,
  ];

  /// (x, y, degrees) of each icon in the tile.
  static const _spots = <(double, double, double)>[
    (14, 12, -12),
    (78, 8, 10),
    (140, 20, -6),
    (40, 62, 8),
    (108, 58, -14),
    (158, 84, 12),
    (12, 112, 6),
    (70, 110, -8),
    (128, 126, 16),
    (30, 158, -4),
    (96, 158, 10),
    (150, 160, -10),
  ];

  /// Recorded tiles by colour, shared by every chat.
  static final Map<int, Future<ui.Picture>> _tiles = {};

  ui.Picture? _tile;
  Color? _color;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final color = context.colors.ink.withValues(alpha: 0.06);
    if (color == _color) return;
    _color = color;
    _tile = null;
    _load(color);
  }

  Future<void> _load(Color color) async {
    final key = color.toARGB32();
    final future = _tiles[key] ??= _record(color);
    try {
      final tile = await future;
      if (mounted && _color == color) setState(() => _tile = tile);
    } catch (_) {
      // No wallpaper, e.g. an icon that didn't load; try again next time.
      _tiles.remove(key);
    }
  }

  static Future<ui.Picture> _record(Color color) async {
    final icons = await Future.wait([
      for (final icon in _icons)
        vg.loadPicture(SvgAssetLoader('assets/icons/${icon.asset}.svg'), null),
    ]);
    final recorder = ui.PictureRecorder();
    const bounds = Rect.fromLTWH(
      0,
      0,
      TikumChatWallpaper.tileSize,
      TikumChatWallpaper.tileSize,
    );
    final canvas = Canvas(recorder, bounds);
    // One layer tinted at once, so crossing strokes don't darken.
    canvas.saveLayer(
      bounds,
      Paint()..colorFilter = ColorFilter.mode(color, BlendMode.srcIn),
    );
    for (var i = 0; i < icons.length; i++) {
      final (x, y, degrees) = _spots[i];
      canvas
        ..save()
        ..translate(x, y)
        ..translate(12, 12)
        ..rotate(degrees * math.pi / 180)
        ..translate(-12, -12)
        ..scale(0.8)
        ..drawPicture(icons[i].picture)
        ..restore();
    }
    canvas.restore();
    return recorder.endRecording();
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _WallpaperPainter(_tile),
      // Scrolling the list doesn't repaint the wallpaper.
      child: RepaintBoundary(child: widget.child),
    );
  }
}

class _WallpaperPainter extends CustomPainter {
  const _WallpaperPainter(this.tile);

  final ui.Picture? tile;

  @override
  void paint(Canvas canvas, Size size) {
    final picture = tile;
    if (picture == null) return;
    const step = TikumChatWallpaper.tileSize;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    for (var y = 0.0; y < size.height; y += step) {
      for (var x = 0.0; x < size.width; x += step) {
        canvas
          ..save()
          ..translate(x, y)
          ..drawPicture(picture)
          ..restore();
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WallpaperPainter oldDelegate) => oldDelegate.tile != tile;
}
