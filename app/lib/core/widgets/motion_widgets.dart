import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../theme.dart';

/// After the next frame (so a new error line is laid out), scrolls the first
/// field whose `hasError` is true into view, 10% down the visible area (the
/// scroll view already sits above the keyboard). Long and enter; a jump
/// under reduced motion. Does nothing when no field has an error.
Future<void> scrollToFirstError(
  BuildContext context,
  List<(bool hasError, GlobalKey key)> fields,
) async {
  final first = fields.where((f) => f.$1).firstOrNull;
  if (first == null) return;
  final duration = TikumMotion.of(context, TikumMotion.long);
  final frame = Completer<void>();
  final binding = WidgetsBinding.instance;
  binding.addPostFrameCallback((_) => frame.complete());
  binding.ensureVisualUpdate();
  await frame.future;
  final target = first.$2.currentContext;
  if (target == null || !target.mounted) return;
  await Scrollable.ensureVisible(
    target,
    duration: duration,
    curve: TikumMotion.enter,
    alignment: 0.1,
  );
}

/// A field that comes and goes: grows and fades in when [visible] turns
/// true, folds away faster when it turns false ([TikumCollapsible] timing).
/// While folding it keeps showing the child it had when last visible; once
/// folded the child leaves the tree.
class TikumReveal extends StatefulWidget {
  const TikumReveal({super.key, required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  State<TikumReveal> createState() => _TikumRevealState();
}

class _TikumRevealState extends State<TikumReveal> {
  /// The child shown while folding away; null once folded.
  Widget? _leaving;

  @override
  void didUpdateWidget(TikumReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible) {
      _leaving = null;
    } else if (oldWidget.visible) {
      _leaving = TikumMotion.reduced(context) ? null : oldWidget.child;
    }
  }

  void _onEnd() {
    if (widget.visible || _leaving == null) return;
    // onEnd can fire while the tree builds (zero-length fold).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.visible) setState(() => _leaving = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    return TikumCollapsible(
      collapsed: !widget.visible,
      onEnd: _onEnd,
      child: widget.visible
          ? widget.child
          : _leaving ?? const SizedBox(width: double.infinity),
    );
  }
}

/// Folds [child] away (height → 0 and fade) when [collapsed]; grows it back
/// when false. The child stays mounted, so its state survives; while
/// collapsed it takes no taps and is hidden from screen readers.
class TikumCollapsible extends StatelessWidget {
  const TikumCollapsible({
    super.key,
    required this.collapsed,
    required this.child,
    this.onEnd,
  });

  final bool collapsed;
  final Widget child;

  /// Called when a fold or a grow finishes.
  final VoidCallback? onEnd;

  @override
  Widget build(BuildContext context) {
    final target = collapsed ? 0.0 : 1.0;
    return IgnorePointer(
      ignoring: collapsed,
      child: ExcludeSemantics(
        excluding: collapsed,
        child: AnimatedOpacity(
          opacity: target,
          duration: TikumMotion.of(context, TikumMotion.short),
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: target),
            duration: collapsed
                ? TikumMotion.exitOf(context, TikumMotion.medium)
                : TikumMotion.of(context, TikumMotion.medium),
            curve: collapsed ? TikumMotion.exit : TikumMotion.enter,
            onEnd: onEnd,
            child: child,
            builder: (context, factor, child) => ClipRect(
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: factor,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A short text that rolls when it changes: the old value slides up and
/// out, the new one slides in from below.
class TikumCountTicker extends StatelessWidget {
  const TikumCountTicker(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final key = ValueKey(text);
    return ClipRect(
      child: AnimatedSwitcher(
        duration: TikumMotion.of(context, TikumMotion.medium),
        switchInCurve: TikumMotion.enter,
        switchOutCurve: TikumMotion.exit,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.center,
          children: [...previous, ?current],
        ),
        transitionBuilder: (child, animation) {
          final incoming = child.key == key;
          final slide = Tween<Offset>(
            begin: Offset(0, incoming ? 1 : -1),
            end: Offset.zero,
          ).animate(animation);
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(position: slide, child: child),
          );
        },
        child: Text(text, key: key, style: style),
      ),
    );
  }
}

/// A value that crossfades when it changes (short): the new one rises 4 px
/// into place while the old one fades out upwards. Under reduced motion it
/// only fades.
class TikumValueSwitcher extends StatelessWidget {
  const TikumValueSwitcher({
    super.key,
    required this.value,
    required this.child,
    this.alignment = AlignmentDirectional.centerStart,
  });

  /// What [child] shows; a change of it starts the crossfade.
  final Object? value;
  final Widget child;

  /// Where the old and the new value meet when one is wider.
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    final key = ValueKey<Object?>(value);
    final rise = TikumMotion.reduced(context) ? 0.0 : 4.0;
    return AnimatedSwitcher(
      duration: TikumMotion.fadeOf(context, TikumMotion.short),
      switchInCurve: TikumMotion.enter,
      switchOutCurve: TikumMotion.exit,
      layoutBuilder: (current, previous) =>
          Stack(alignment: alignment, children: [...previous, ?current]),
      transitionBuilder: (child, animation) {
        final incoming = child.key == key;
        final from = incoming ? rise : -rise;
        return FadeTransition(
          opacity: animation,
          child: AnimatedBuilder(
            animation: animation,
            child: child,
            builder: (context, child) => Transform.translate(
              offset: Offset(0, from * (1 - animation.value)),
              child: child,
            ),
          ),
        );
      },
      child: KeyedSubtree(key: key, child: child),
    );
  }
}

/// Builds with `flashing` true for [duration] after [value] changes (never
/// on the first build), so a picker can tint its border when its value
/// moves (e.g. End after picking Start).
class TikumChangeFlash extends StatefulWidget {
  const TikumChangeFlash({
    super.key,
    required this.value,
    required this.builder,
  });

  final Object? value;
  final Widget Function(BuildContext context, bool flashing) builder;

  /// How long the tint stays.
  static const duration = Duration(milliseconds: 400);

  /// The tint: the accent.
  static Color tintOf(BuildContext context) => context.colors.accent;

  @override
  State<TikumChangeFlash> createState() => _TikumChangeFlashState();
}

class _TikumChangeFlashState extends State<TikumChangeFlash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flash = AnimationController(
    vsync: this,
    duration: TikumChangeFlash.duration,
  )..addStatusListener(_onStatus);

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) setState(() {});
  }

  @override
  void didUpdateWidget(TikumChangeFlash oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The build that follows reads isAnimating.
    if (widget.value != oldWidget.value) _flash.forward(from: 0);
  }

  @override
  void dispose() {
    _flash.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _flash.isAnimating);
}

/// The list under a segmented control. When [tab] changes, the new list
/// comes in from the tapped side: both move 8% of the width away from it
/// while they crossfade (medium). The old one takes no taps and is hidden
/// from screen readers while it leaves.
class TikumTabSwitcher extends StatefulWidget {
  const TikumTabSwitcher({super.key, required this.tab, required this.child});

  final int tab;
  final Widget child;

  @override
  State<TikumTabSwitcher> createState() => _TikumTabSwitcherState();
}

class _TikumTabSwitcherState extends State<TikumTabSwitcher> {
  /// Whether the last change went to the right.
  bool _forward = true;

  @override
  void didUpdateWidget(TikumTabSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tab != oldWidget.tab) _forward = widget.tab > oldWidget.tab;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: TikumMotion.of(context, TikumMotion.medium),
      reverseDuration: TikumMotion.exitOf(context, TikumMotion.medium),
      switchInCurve: TikumMotion.enter,
      // The leaving side runs its animation backwards.
      switchOutCurve: TikumMotion.exit.flipped,
      // Both sides start at the top, so the new side doesn't jump when the
      // old one is taller.
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        fit: StackFit.passthrough,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, animation) {
        final entering = child.key == ValueKey(widget.tab);
        final dx = entering == _forward ? 0.08 : -0.08;
        return IgnorePointer(
          ignoring: !entering,
          child: ExcludeSemantics(
            excluding: !entering,
            child: FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: Offset(dx, 0),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ),
          ),
        );
      },
      child: KeyedSubtree(key: ValueKey(widget.tab), child: widget.child),
    );
  }
}

/// Lights [child] up once in the accent when [value] changes (a setting
/// that was just saved): tinted at first, then fading. Not on the first
/// build, nor for a value that arrives late (from null). Nothing under
/// reduced motion.
class TikumRowFlash extends StatefulWidget {
  const TikumRowFlash({super.key, required this.value, required this.child});

  final Object? value;
  final Widget child;

  static const duration = Duration(milliseconds: 900);

  @override
  State<TikumRowFlash> createState() => _TikumRowFlashState();
}

class _TikumRowFlashState extends State<TikumRowFlash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flash = AnimationController(
    vsync: this,
    duration: TikumRowFlash.duration,
    value: 1,
  );

  /// Full until 30%, then out.
  late final Animation<double> _tint = _flash.drive(
    Tween(
      begin: 0.22,
      end: 0.0,
    ).chain(CurveTween(curve: const Interval(0.3, 1))),
  );

  @override
  void didUpdateWidget(TikumRowFlash oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != null &&
        widget.value != oldWidget.value &&
        !TikumMotion.reduced(context)) {
      _flash.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _flash.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _tint,
    child: widget.child,
    builder: (context, child) => ColoredBox(
      color: context.colors.accent.withValues(alpha: _tint.value),
      child: child,
    ),
  );
}

/// A ring in the accent colour that grows out of [child] and fades once
/// each time [on] turns true (never on the first build). Nothing under
/// reduced motion.
class TikumPulse extends StatefulWidget {
  const TikumPulse({
    super.key,
    required this.on,
    required this.radius,
    required this.child,
  });

  final bool on;

  /// The corner radius of [child].
  final double radius;
  final Widget child;

  static const duration = Duration(milliseconds: 500);

  @override
  State<TikumPulse> createState() => _TikumPulseState();
}

class _TikumPulseState extends State<TikumPulse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ring = AnimationController(
    vsync: this,
    duration: TikumPulse.duration,
    value: 1,
  );

  @override
  void didUpdateWidget(TikumPulse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.on && !oldWidget.on && !TikumMotion.reduced(context)) {
      _ring.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _ring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _RingPainter(
      _ring,
      context.colors.accent,
      widget.radius,
    ),
    child: widget.child,
  );
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.progress, this.color, this.radius)
    : super(repaint: progress);

  final Animation<double> progress;
  final Color color;
  final double radius;

  /// How far the ring travels.
  static const double _reach = 8;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress.value == 1) return;
    final t = TikumMotion.enter.transform(progress.value);
    final grown = _reach * t;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        (Offset.zero & size).inflate(grown),
        Radius.circular(radius + grown),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color.withValues(alpha: 0.9 * (1 - t)),
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}

/// Fades [child] in from [rise] px below once, on first build, after
/// index * 40 ms (index capped at 4).
class TikumStaggeredFadeIn extends StatelessWidget {
  const TikumStaggeredFadeIn({
    super.key,
    required this.index,
    this.rise = 8,
    required this.child,
  });

  final int index;
  final double rise;
  final Widget child;

  static const _step = Duration(milliseconds: 40);
  static const _maxIndex = 4;

  @override
  Widget build(BuildContext context) {
    final reduced = TikumMotion.reduced(context);
    final delay = _step * math.min(math.max(index, 0), _maxIndex);
    final total = delay + TikumMotion.medium;
    return TweenAnimationBuilder<double>(
      // Only a change of `end` replays the animation, so rebuilds don't.
      tween: Tween(begin: reduced ? 1.0 : 0.0, end: 1.0),
      duration: reduced ? Duration.zero : total,
      curve: Interval(
        delay.inMicroseconds / total.inMicroseconds,
        1,
        curve: TikumMotion.enter,
      ),
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, rise * (1 - t)),
          child: child,
        ),
      ),
    );
  }
}

/// A column of keyed children that animates its changes.
///
/// A child whose key disappears stays on screen (same element, same State)
/// for [removeHold], then folds away with [TikumCollapsible]'s timing. A new
/// key grows in. A key whose index changed slides from where it was (FLIP,
/// medium, enter). Under reduced motion the hold is kept, so a confirmation
/// stays readable, but every fold, grow and slide is instant.
class TikumAnimatedColumn extends StatefulWidget {
  const TikumAnimatedColumn({
    super.key,
    required this.children,
    this.removeHold = Duration.zero,
    this.crossAxisAlignment = CrossAxisAlignment.stretch,
  });

  /// Every child must have a non-null, unique [Key].
  final List<Widget> children;

  /// How long a removed child stays fully visible before it folds.
  final Duration removeHold;

  final CrossAxisAlignment crossAxisAlignment;

  @override
  State<TikumAnimatedColumn> createState() => _TikumAnimatedColumnState();
}

class _TikumAnimatedColumnState extends State<TikumAnimatedColumn>
    with TickerProviderStateMixin {
  List<_SlotData> _slots = [];

  /// Visual positions from before a reorder, read again after the next
  /// layout to start the slides.
  Map<Key, Offset>? _pendingFrom;

  @override
  void initState() {
    super.initState();
    _assertKeys();
    _slots = [
      for (final c in widget.children) _SlotData(c.key!, c, _Mover(this)),
    ];
  }

  @override
  void didUpdateWidget(TikumAnimatedColumn oldWidget) {
    super.didUpdateWidget(oldWidget);
    _assertKeys();
    final reduced = TikumMotion.reduced(context);
    final before = reduced ? null : _positions();
    final oldIndex = {for (var i = 0; i < _slots.length; i++) _slots[i].key: i};
    _sync(grow: !reduced);
    if (before == null) return;
    final from = <Key, Offset>{};
    for (var i = 0; i < _slots.length; i++) {
      final key = _slots[i].key;
      final was = oldIndex[key];
      final pos = before[key];
      if (was != null && was != i && pos != null) from[key] = pos;
    }
    if (from.isEmpty) return;
    _pendingFrom = from;
    // Make sure the host lays out this frame so the slides start before
    // the new order is painted.
    context.findRenderObject()?.markNeedsLayout();
  }

  @override
  void dispose() {
    for (final s in _slots) {
      s.hold?.dispose();
      s.mover.controller.dispose();
    }
    super.dispose();
  }

  void _assertKeys() {
    assert(
      widget.children.every((c) => c.key != null),
      'Every TikumAnimatedColumn child needs a Key.',
    );
    assert(
      widget.children.map((c) => c.key).toSet().length ==
          widget.children.length,
      'TikumAnimatedColumn children need unique keys.',
    );
  }

  /// Merges the new children into the slots. Leaving slots stay right after
  /// the kept slot that preceded them.
  void _sync({required bool grow}) {
    final byKey = {for (final s in _slots) s.key: s};
    final newKeys = {for (final c in widget.children) c.key!};
    final leading = <_SlotData>[];
    final after = <Key, List<_SlotData>>{};
    Key? anchor;
    for (final s in _slots) {
      if (newKeys.contains(s.key)) {
        anchor = s.key;
      } else if (_leave(s)) {
        (anchor == null ? leading : after.putIfAbsent(anchor, () => [])).add(s);
      }
    }
    final next = <_SlotData>[...leading];
    for (final c in widget.children) {
      final key = c.key!;
      final s = byKey[key];
      if (s == null) {
        next.add(_SlotData(key, c, _Mover(this), grow: grow));
      } else {
        s.child = c;
        if (s.leaving) _revive(s);
        next.add(s);
      }
      next.addAll(after[key] ?? const []);
    }
    for (final s in _slots) {
      if (!next.contains(s)) _disposeLater(s);
    }
    _slots = next;
  }

  /// Starts [s] leaving. Returns false when it should be dropped right away.
  bool _leave(_SlotData s) {
    if (s.leaving) return true;
    final hold = widget.removeHold;
    final fold = TikumMotion.exitOf(context, TikumMotion.medium);
    if (hold == Duration.zero && fold == Duration.zero) return false;
    s.leaving = true;
    if (hold == Duration.zero) {
      s.collapsed = true;
      return true;
    }
    final controller = AnimationController(vsync: this, duration: hold);
    s.hold = controller;
    controller.addStatusListener((status) {
      if (status != AnimationStatus.completed || s.hold != controller) return;
      s.hold = null;
      controller.dispose();
      if (!mounted) return;
      if (TikumMotion.exitOf(context, TikumMotion.medium) == Duration.zero) {
        _remove(s);
      } else {
        setState(() => s.collapsed = true);
      }
    });
    controller.forward();
    return true;
  }

  void _revive(_SlotData s) {
    s.hold?.dispose();
    s.hold = null;
    s.leaving = false;
    s.collapsed = false;
  }

  void _onFoldEnd(_SlotData s) {
    if (s.leaving && s.collapsed) _remove(s);
  }

  void _remove(_SlotData s) {
    if (!mounted || !_slots.contains(s)) return;
    setState(() => _slots.remove(s));
    _disposeLater(s);
  }

  /// The slot's render box detaches in the next build, so its controller is
  /// disposed after that frame.
  void _disposeLater(_SlotData s) {
    s.hold?.dispose();
    s.hold = null;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => s.mover.controller.dispose(),
    );
  }

  /// Current visual position of every slot, relative to the column.
  Map<Key, Offset>? _positions() {
    final host = context.findRenderObject();
    if (host is! RenderBox || !host.hasSize) return null;
    final map = <Key, Offset>{};
    _visitSlots(host, (r, offset) => map[r.slotKey] = offset + r.mover.offset);
    return map;
  }

  static void _visitSlots(
    RenderObject host,
    void Function(_RenderFlip slot, Offset offset) visit,
  ) {
    host.visitChildren((flex) {
      flex.visitChildren((c) {
        if (c is _RenderFlip) {
          visit(c, (c.parentData! as BoxParentData).offset);
        }
      });
    });
  }

  /// Runs during the host's layout, after the column placed its children
  /// and before anything is painted.
  void _afterLayout(RenderBox host) {
    final from = _pendingFrom;
    if (from == null) return;
    _pendingFrom = null;
    _visitSlots(host, (r, offset) {
      final old = from[r.slotKey];
      if (old == null) return;
      final delta = old - offset;
      if (delta.distance < 0.5) return;
      r.mover.start = delta;
      r.mover.controller
        ..duration = TikumMotion.medium
        ..forward(from: 0);
    });
  }

  @override
  Widget build(BuildContext context) {
    return _FlipHost(
      onLayout: _afterLayout,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: widget.crossAxisAlignment,
        children: [
          for (final s in _slots)
            _Slot(
              key: ValueKey<Key>(s.key),
              slotKey: s.key,
              mover: s.mover,
              collapsed: s.collapsed,
              grow: s.grow,
              onFoldEnd: () => _onFoldEnd(s),
              child: s.child,
            ),
        ],
      ),
    );
  }
}

class _SlotData {
  _SlotData(this.key, this.child, this.mover, {this.grow = false});

  final Key key;
  Widget child;
  final _Mover mover;

  /// Whether the slot grows in when it first builds.
  final bool grow;
  bool leaving = false;
  bool collapsed = false;
  AnimationController? hold;
}

/// The FLIP offset of one slot: [start] scaled down to zero as [controller]
/// runs from 0 to 1.
class _Mover {
  _Mover(TickerProvider vsync)
    : controller = AnimationController(vsync: vsync, value: 1);

  final AnimationController controller;
  Offset start = Offset.zero;

  Offset get offset =>
      start * (1 - TikumMotion.enter.transform(controller.value));
}

class _Slot extends StatefulWidget {
  const _Slot({
    super.key,
    required this.slotKey,
    required this.mover,
    required this.collapsed,
    required this.grow,
    required this.onFoldEnd,
    required this.child,
  });

  final Key slotKey;
  final _Mover mover;
  final bool collapsed;
  final bool grow;
  final VoidCallback onFoldEnd;
  final Widget child;

  @override
  State<_Slot> createState() => _SlotState();
}

class _SlotState extends State<_Slot> {
  late bool _entered = !widget.grow;

  @override
  void initState() {
    super.initState();
    if (!_entered) {
      // Build once folded, then open, so TikumCollapsible animates the grow.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _entered = true);
      });
    }
  }

  @override
  void didUpdateWidget(_Slot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.collapsed && !_entered) {
      // Removed before it started growing: there is no fold to wait for.
      _entered = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onFoldEnd();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _FlipTranslate(
      slotKey: widget.slotKey,
      mover: widget.mover,
      child: TikumCollapsible(
        collapsed: widget.collapsed || !_entered,
        onEnd: widget.onFoldEnd,
        child: widget.child,
      ),
    );
  }
}

/// Calls [onLayout] right after its child (the column) is laid out.
class _FlipHost extends SingleChildRenderObjectWidget {
  const _FlipHost({required this.onLayout, super.child});

  final ValueChanged<RenderBox> onLayout;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFlipHost(onLayout);

  @override
  void updateRenderObject(BuildContext context, _RenderFlipHost renderObject) {
    renderObject.onLayout = onLayout;
  }
}

class _RenderFlipHost extends RenderProxyBox {
  _RenderFlipHost(this.onLayout);

  ValueChanged<RenderBox> onLayout;

  @override
  void performLayout() {
    super.performLayout();
    onLayout(this);
  }
}

/// Paints (and hit-tests) its child shifted by the slot's FLIP offset,
/// without a rebuild per frame.
class _FlipTranslate extends SingleChildRenderObjectWidget {
  const _FlipTranslate({
    required this.slotKey,
    required this.mover,
    super.child,
  });

  final Key slotKey;
  final _Mover mover;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFlip(slotKey, mover);

  @override
  void updateRenderObject(BuildContext context, _RenderFlip renderObject) {
    renderObject
      ..slotKey = slotKey
      ..mover = mover;
  }
}

class _RenderFlip extends RenderProxyBox {
  _RenderFlip(this.slotKey, this._mover);

  Key slotKey;

  _Mover get mover => _mover;
  _Mover _mover;
  set mover(_Mover value) {
    if (identical(value, _mover)) return;
    if (attached) _mover.controller.removeListener(markNeedsPaint);
    _mover = value;
    if (attached) _mover.controller.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _mover.controller.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _mover.controller.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset + _mover.offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return result.addWithPaintOffset(
      offset: _mover.offset,
      position: position,
      hitTest: (result, position) =>
          super.hitTestChildren(result, position: position),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final o = _mover.offset;
    transform.translateByDouble(o.dx, o.dy, 0, 1);
  }
}
