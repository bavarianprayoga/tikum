part of 'chat_widgets.dart';

// ---------------------------------------------------------------------------
// Long-press focus view
// ---------------------------------------------------------------------------

/// One row of the focus view's menu: a 20px leading icon and the label.
/// [alert] rows (Unsend, Delete, Report) are in the palette's alertText.
/// [onSelected] runs once the view has closed.
class TikumFocusAction {
  const TikumFocusAction({
    required this.icon,
    required this.label,
    required this.onSelected,
    this.alert = false,
  });

  final TikumIcons icon;
  final String label;
  final VoidCallback onSelected;
  final bool alert;
}

/// Opens the focus view over the whole screen for the message drawn at
/// [rect] (global): the screen dims and blurs, [bubble] is drawn again in
/// place and lifts, the [emojis] bar sits above it and the menu below it,
/// on the sender's side ([isMe]). [leadingInset] is where others' bubble
/// starts in its row (after the avatar column), and [bubbleWidth] how wide
/// the bubble is in it: a menu beside the bar keeps clear of it.
///
/// Back, a tap outside, an emoji or a menu row closes it. [onReact] gets
/// the picked emoji and its button's global rect at once, while the view
/// closes. Completes once the view has closed, with the chosen menu row
/// (null otherwise); the caller runs its [TikumFocusAction.onSelected].
Future<TikumFocusAction?> showTikumMessageFocus(
  BuildContext context, {
  required Rect rect,
  required bool isMe,
  double leadingInset = 0,
  double bubbleWidth = 0,
  required Widget Function(double lift) bubble,
  List<String> emojis = const [],
  String? selected,
  void Function(String emoji, Rect from)? onReact,
  List<TikumFocusAction> actions = const [],
  List<TikumFocusAction> destructive = const [],
  String label = 'Message options',
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final overlay = navigator.overlay?.context.findRenderObject();
  final local = overlay is RenderBox && overlay.hasSize
      ? Rect.fromPoints(
          overlay.globalToLocal(rect.topLeft),
          overlay.globalToLocal(rect.bottomRight),
        )
      : rect;
  TikumHaptics.lift();
  // The view runs its own motion, both ways; the route itself is instant.
  return navigator.push(
    PageRouteBuilder<TikumFocusAction>(
      opaque: false,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => TikumMessageFocus(
        rect: local,
        isMe: isMe,
        leadingInset: leadingInset,
        bubbleWidth: bubbleWidth,
        bubble: bubble,
        emojis: emojis,
        selected: selected,
        onReact: onReact,
        actions: actions,
        destructive: destructive,
        label: label,
      ),
    ),
  );
}

/// The focus view's page (see [showTikumMessageFocus]).
///
/// Opening (medium, enter): the scrim fades in and blurs 0 → 6; the bubble
/// lifts 3% from its sender's side with a soft shadow, moving only as far
/// as it must for the bar to fit under the app bar and the menu above the
/// bottom inset (a bubble taller than 45% of the screen is cut there with
/// a fade as it lifts; on a short screen the menu goes beside the bar);
/// the bar grows from 60% at the bubble's edge with the emoji landing
/// 25 ms apart; the menu fades and scales in from 94% 40 ms later. Closing
/// reverses it all at the exit speed. Under reduced motion everything
/// fades (100 ms) and nothing moves.
class TikumMessageFocus extends StatefulWidget {
  const TikumMessageFocus({
    super.key,
    required this.rect,
    required this.isMe,
    this.leadingInset = 0,
    this.bubbleWidth = 0,
    required this.bubble,
    this.emojis = const [],
    this.selected,
    this.onReact,
    this.actions = const [],
    this.destructive = const [],
    this.label = 'Message options',
  });

  /// What a screen reader calls the view.
  final String label;

  /// The message's row, in the view's coordinates.
  final Rect rect;
  final bool isMe;
  final double leadingInset, bubbleWidth;

  /// The message drawn again; [lift] (0 → 1) sets its shadow.
  final Widget Function(double lift) bubble;
  final List<String> emojis;

  /// My current reaction, tinted in the bar.
  final String? selected;
  final void Function(String emoji, Rect from)? onReact;
  final List<TikumFocusAction> actions, destructive;

  static const double gap = 8;
  static const double screenMargin = 10;
  static const double maxBubbleShare = 0.45;
  static const double liftScale = 1.03;
  static const double barHeight = 58;
  static const double menuWidth = 220;
  static const double rowHeight = TikumMenuRow.height;

  /// The chat header under the status bar.
  static const double headerHeight = 62;

  @override
  State<TikumMessageFocus> createState() => _TikumMessageFocusState();
}

class _TikumMessageFocusState extends State<TikumMessageFocus>
    with SingleTickerProviderStateMixin {
  int get _emojiStep => TikumMotion.emojiStep.inMilliseconds;
  int get _menuDelay => TikumMotion.stagger.inMilliseconds;

  late final AnimationController _motion = AnimationController(vsync: this);
  bool _started = false;
  bool _reduced = false;
  bool _closing = false;

  /// Where the opening had come when it closed.
  double _closedAt = 1;

  int get _medium => TikumMotion.medium.inMilliseconds;
  int get _short => TikumMotion.short.inMilliseconds;

  /// The opening's whole length: the last emoji lands 25 ms after the one
  /// before it.
  Duration get _opening =>
      TikumMotion.medium +
      TikumMotion.emojiStep * math.max(0, widget.emojis.length - 1);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = TikumMotion.reduced(context);
    final fade = TikumMotion.fadeOf(context, TikumMotion.medium);
    _motion
      ..duration = _reduced ? fade : TikumMotion.of(context, _opening)
      ..reverseDuration = _reduced
          ? fade
          : TikumMotion.exitOf(context, TikumMotion.medium);
    if (!_started) {
      _started = true;
      _motion.forward();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  /// A part's progress (0 → 1): opening, it starts [startMs] in and takes
  /// [lengthMs] (enter); closing, every part follows the exit curve.
  double _part(int startMs, int lengthMs) {
    final v = _motion.value;
    if (_closing) return TikumMotion.exit.flipped.transform(v);
    if (_reduced) return v;
    return TikumMotion.enter.transform(_fade(startMs, lengthMs));
  }

  /// A part's opacity (0 → 1): even over the same time as its [_part], so
  /// the fade is seen; closing, evenly back from where it was.
  double _fade(int startMs, int lengthMs) {
    if (_reduced) return _motion.value;
    double at(double v) =>
        ((v * _motion.duration!.inMilliseconds - startMs) / lengthMs).clamp(
          0.0,
          1.0,
        );
    if (!_closing) return at(_motion.value);
    return _closedAt == 0 ? 0 : at(_closedAt) * _motion.value / _closedAt;
  }

  Future<void> _close([TikumFocusAction? chosen]) async {
    if (_closing) return;
    setState(() {
      _closing = true;
      _closedAt = _motion.value;
    });
    await _motion.reverse().orCancel.catchError((Object _) {});
    if (mounted) Navigator.of(context).pop(chosen);
  }

  void _pick(String emoji, Rect from) {
    if (_closing) return;
    widget.onReact?.call(emoji, from);
    _close();
  }

  /// [child] (the bubble, [full] tall) cut to its box with a fade at the
  /// bottom, as far as [cut] (0 → 1).
  Widget _capped(Widget child, double full, double cut) {
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          _white,
          _white,
          _white.withValues(alpha: 1 - cut),
        ],
        stops: const [0, 0.82, 1],
      ).createShader(bounds),
      child: ClipRect(
        clipper: const TikumOverhangClipper(TikumBubbleShape.tailWidth),
        child: OverflowBox(
          alignment: Alignment.topCenter,
          minHeight: full,
          maxHeight: full,
          child: child,
        ),
      ),
    );
  }

  /// [menu], scrolling within [maxHeight] when it [scrolls].
  static Widget _scrollable(
    Widget menu, {
    required bool scrolls,
    required double maxHeight,
  }) {
    if (!scrolls) return menu;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SingleChildScrollView(child: menu),
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final size = media.size;
    final r = widget.rect;
    final isMe = widget.isMe;
    final emojis = widget.emojis;
    final hasBar = emojis.isNotEmpty;
    final barWidth = emojis.length * 48.0 + (emojis.length - 1) * 2 + 10;
    final rows = widget.actions.length + widget.destructive.length;
    final divided = widget.actions.isNotEmpty && widget.destructive.isNotEmpty;
    final menuHeight = rows == 0
        ? 0.0
        : 12 + rows * TikumMessageFocus.rowHeight + (divided ? 13 : 0);
    const gap = TikumMessageFocus.gap;

    final top =
        media.padding.top +
        TikumMessageFocus.headerHeight +
        12 +
        (hasBar ? TikumMessageFocus.barHeight + gap : 0);
    final bottom =
        size.height -
        math.max(media.padding.bottom, media.viewInsets.bottom) -
        12;
    // The bubble's height, the chip hanging under it included, and its
    // top: capped at 45% of the screen and at what the bar and [below]
    // leave free, so the menu is always on screen (a tall photo message on
    // a short phone).
    (double, double) place(double below) {
      final height = math.max(
        48.0,
        math.min(
          math.min(r.height, size.height * TikumMessageFocus.maxBubbleShare),
          bottom - top - below,
        ),
      );
      return (height, math.max(top, math.min(r.top, bottom - below - height)));
    }

    var (height, y) = place(rows == 0 ? 0 : menuHeight + gap);
    // On a short screen (landscape, split screen) the bar, the bubble and
    // the menu may not all fit: the menu then rides up over the bubble's
    // lower part, and scrolls when even it alone is taller than the screen.
    final menuMinTop = media.padding.top + TikumMessageFocus.screenMargin;
    final menuSpace = math.max(0.0, bottom - menuMinTop);
    final menuScrolls = menuHeight > menuSpace;
    final menuTop = math.max(
      menuMinTop,
      math.min(y + height + gap, bottom - math.min(menuHeight, menuSpace)),
    );

    const margin = TikumMessageFocus.screenMargin;
    double alignX(double width) {
      final x = isMe ? r.right - width : r.left + widget.leadingInset;
      return x.clamp(margin, math.max(margin, size.width - margin - width));
    }

    // Where it would ride up over the bar too, the menu goes beside the bar
    // if the screen is wide enough, so that every emoji stays in reach. The
    // bubble then has the height under the bar to itself; the menu goes
    // past a wide one, as far as the screen allows.
    const menuWidth = TikumMessageFocus.menuWidth;
    final barLeft = alignX(barWidth);
    final inset = widget.leadingInset;
    final wide = math.max(
      0.0,
      (inset + widget.bubbleWidth) * TikumMessageFocus.liftScale -
          inset -
          barWidth,
    );
    final minLeft = media.padding.left + margin;
    final maxLeft = size.width - media.padding.right - margin - menuWidth;
    final beside = isMe ? barLeft - gap - menuWidth : barLeft + barWidth + gap;
    var menuLeft = alignX(menuWidth);
    if (hasBar && menuTop < y - gap && beside >= minLeft && beside <= maxLeft) {
      (height, y) = place(0);
      menuLeft = isMe
          ? math.max(minLeft, beside - wide)
          : math.min(maxLeft, beside + wide);
    }
    // How much of the bubble shows; one lower than its place keeps its own
    // height there, mine in the middle.
    final shown = math.min(height, r.height);

    final dark = Theme.of(context).brightness == Brightness.dark;
    final scrim = dark ? _black50 : const Color(0x4D1F1F1F);
    final senderSide = isMe ? Alignment.centerRight : Alignment.centerLeft;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Semantics(
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: widget.label,
        child: Material(
          type: MaterialType.transparency,
          child: AnimatedBuilder(
            animation: _motion,
            builder: (context, _) {
              final scrimIn = _fade(0, _medium);
              final lift = _part(0, _medium);
              final barIn = _part(0, _medium);
              final barFade = _fade(0, _short);
              final menuIn = _part(_menuDelay, _medium);
              final menuFade = _fade(_menuDelay, _short);
              // Starts and ends exactly on the message in the list.
              final moved = _reduced ? 1.0 : lift;
              final dy = (y - r.top) * moved;
              final cut = shown + (r.height - shown) * (1 - moved);
              return Stack(
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      onTap: _close,
                      child: BackdropFilter(
                        filter: ui.ImageFilter.blur(
                          sigmaX: 6 * scrimIn,
                          sigmaY: 6 * scrimIn,
                        ),
                        child: ColoredBox(
                          color: scrim.withValues(alpha: scrim.a * scrimIn),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: r.left,
                    top: r.top + dy,
                    width: r.width,
                    height: math.max(height, cut),
                    child: AbsorbPointer(
                      child: ExcludeSemantics(
                        child: Transform.scale(
                          scale: _reduced
                              ? 1
                              : 1 + (TikumMessageFocus.liftScale - 1) * lift,
                          alignment: senderSide,
                          child: Align(
                            alignment: Alignment(0, isMe ? moved - 1 : -1),
                            child: SizedBox(
                              height: cut,
                              child: shown < r.height
                                  ? _capped(
                                      widget.bubble(lift),
                                      r.height,
                                      moved,
                                    )
                                  : widget.bubble(lift),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (hasBar)
                    Positioned(
                      left: barLeft,
                      top: y - gap - TikumMessageFocus.barHeight,
                      child: Opacity(
                        opacity: barFade,
                        child: Transform.scale(
                          scale: _reduced ? 1 : 0.6 + 0.4 * barIn,
                          alignment: isMe
                              ? Alignment.bottomRight
                              : Alignment.bottomLeft,
                          child: TikumReactionBar(
                            emojis: emojis,
                            selected: widget.selected,
                            onPick: _pick,
                            moving: !_reduced,
                            progress: (i) => _part(_emojiStep * i, _medium),
                          ),
                        ),
                      ),
                    ),
                  if (rows > 0)
                    Positioned(
                      left: menuLeft,
                      top: menuTop,
                      child: Opacity(
                        opacity: menuFade,
                        child: Transform.scale(
                          scale: _reduced ? 1 : 0.94 + 0.06 * menuIn,
                          alignment: isMe
                              ? Alignment.topRight
                              : Alignment.topLeft,
                          child: _scrollable(
                            _FocusMenu(
                              actions: widget.actions,
                              destructive: widget.destructive,
                              onSelected: _close,
                            ),
                            scrolls: menuScrolls,
                            maxHeight: menuSpace,
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The reactions above a held message: a Surface pill (radius 30) of
/// 48x48 emoji buttons. [selected] (mine) is tinted accent 26%; picking it
/// again removes it. [onPick] gets the button's global rect too, where
/// the emoji flies from. [progress] lands each emoji (translate 8 → 0,
/// scale 0.4 → 1, fade); without [moving] it only fades.
class TikumReactionBar extends StatelessWidget {
  const TikumReactionBar({
    super.key,
    required this.emojis,
    this.selected,
    required this.onPick,
    this.progress,
    this.moving = true,
  });

  final List<String> emojis;
  final String? selected;
  final void Function(String emoji, Rect from) onPick;
  final double Function(int index)? progress;
  final bool moving;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: const BorderRadius.all(Radius.circular(30)),
        boxShadow: [
          BoxShadow(
            color: _black.withValues(alpha: 0.35),
            blurRadius: 28,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [
            for (var i = 0; i < emojis.length; i++)
              _landing(i, _emojiButton(emojis[i])),
          ],
        ),
      ),
    );
  }

  Widget _landing(int index, Widget child) {
    final p = (progress?.call(index) ?? 1).clamp(0.0, 1.0);
    if (moving) {
      child = Transform.translate(
        offset: Offset(0, 8 * (1 - p)),
        child: Transform.scale(scale: 0.4 + 0.6 * p, child: child),
      );
    }
    return Opacity(opacity: p, child: child);
  }

  Widget _emojiButton(String emoji) {
    final mine = emoji == selected;
    return Builder(
      builder: (context) {
        void pick() {
          final box = context.findRenderObject();
          final from = box is RenderBox && box.hasSize
              ? box.localToGlobal(Offset.zero) & box.size
              : Rect.zero;
          onPick(emoji, from);
        }

        return Semantics(
          button: true,
          selected: mine,
          label: mine ? 'Remove reaction $emoji' : 'React with $emoji',
          onTap: pick,
          excludeSemantics: true,
          child: Material(
            color: mine
                ? context.colors.accent.withValues(alpha: 0.26)
                : const Color(0x00000000),
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: pick,
              child: SizedBox(
                width: 48,
                height: 48,
                child: Center(
                  child: Text(
                    emoji,
                    style: const TextStyle(fontSize: 25, height: 1),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The menu under a held message or chat ([TikumMenuPanel]), with a divider
/// before the [destructive] rows.
class _FocusMenu extends StatelessWidget {
  const _FocusMenu({
    required this.actions,
    required this.destructive,
    required this.onSelected,
  });

  final List<TikumFocusAction> actions, destructive;
  final ValueChanged<TikumFocusAction> onSelected;

  Widget _row(TikumFocusAction a) => TikumMenuRow(
    icon: a.icon,
    label: a.label,
    alert: a.alert,
    onTap: () => onSelected(a),
  );

  @override
  Widget build(BuildContext context) => TikumMenuPanel(
    width: TikumMessageFocus.menuWidth,
    children: [
      for (final a in actions) _row(a),
      if (actions.isNotEmpty && destructive.isNotEmpty)
        Container(
          height: 1,
          margin: const EdgeInsets.symmetric(vertical: 6),
          color: context.colors.border,
        ),
      for (final a in destructive) _row(a),
    ],
  );
}

// ---------------------------------------------------------------------------
// Reaction flight
// ---------------------------------------------------------------------------

/// Flies [emoji] from [from] (global) to the reaction chip's spot, which
/// [to] gives in global coordinates each frame (null: where it last was):
/// a quadratic arc rising ~46 px at the midpoint, scale 1 → 1.3 → 0.55,
/// over 420 ms (standard), over everything. [onLanded] runs when it
/// arrives. Not used under reduced motion.
void flyTikumReaction(
  BuildContext context, {
  required String emoji,
  required Offset from,
  required Offset? Function() to,
  required VoidCallback onLanded,
}) {
  final duration = TikumMotion.of(context, TikumMotion.reactionFlight);
  if (duration == Duration.zero) {
    onLanded();
    return;
  }
  final overlay = Overlay.of(context, rootOverlay: true);
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _ReactionFlight(
      duration: duration,
      emoji: emoji,
      from: from,
      to: to,
      overlay: overlay,
      onDone: () {
        entry.remove();
        entry.dispose();
        onLanded();
      },
    ),
  );
  overlay.insert(entry);
}

class _ReactionFlight extends StatefulWidget {
  const _ReactionFlight({
    required this.duration,
    required this.emoji,
    required this.from,
    required this.to,
    required this.overlay,
    required this.onDone,
  });

  final String emoji;
  final Offset from;
  final Offset? Function() to;
  final OverlayState overlay;
  final VoidCallback onDone;

  final Duration duration;

  @override
  State<_ReactionFlight> createState() => _ReactionFlightState();
}

class _ReactionFlightState extends State<_ReactionFlight>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flight = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  late Offset _target = widget.from;

  @override
  void initState() {
    super.initState();
    _flight.addStatusListener((status) {
      if (status == AnimationStatus.completed) widget.onDone();
    });
    _flight.forward();
  }

  @override
  void dispose() {
    _flight.dispose();
    super.dispose();
  }

  Offset _local(Offset global) {
    final box = widget.overlay.context.findRenderObject();
    return box is RenderBox && box.hasSize ? box.globalToLocal(global) : global;
  }

  /// 1 → 1.3 at 45% → 0.55.
  static double _scale(double t) =>
      t <= 0.45 ? 1 + 0.3 * (t / 0.45) : 1.3 - 0.75 * ((t - 0.45) / 0.55);

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: AnimatedBuilder(
            animation: _flight,
            builder: (context, _) {
              _target = widget.to() ?? _target;
              final t = TikumMotion.standard.transform(_flight.value);
              final p0 = _local(widget.from);
              final p1 = _local(_target);
              // A control point 92 px up puts the arc's middle 46 px up.
              final c = Offset((p0.dx + p1.dx) / 2, (p0.dy + p1.dy) / 2 - 92);
              final u = 1 - t;
              final p = p0 * (u * u) + c * (2 * u * t) + p1 * (t * t);
              return Stack(
                children: [
                  Positioned(
                    left: p.dx - 15,
                    top: p.dy - 15,
                    width: 30,
                    height: 30,
                    child: Transform.scale(
                      scale: _scale(t),
                      child: Center(
                        child: Text(
                          widget.emoji,
                          style: const TextStyle(fontSize: 25, height: 1),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
