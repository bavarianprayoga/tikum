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

/// Clips to the box and [overhang] more on each side.
class TikumOverhangClipper extends CustomClipper<Rect> {
  const TikumOverhangClipper(this.overhang);

  final double overhang;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-overhang, 0, size.width + overhang, size.height);

  @override
  Rect getApproximateClipRect(Size size) => getClip(size);

  @override
  bool shouldReclip(TikumOverhangClipper old) => old.overhang != overhang;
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
    this.overhang = 0,
  });

  final bool collapsed;
  final Widget child;

  /// Called when a fold or a grow finishes.
  final VoidCallback? onEnd;

  /// How far [child] may draw past its sides, e.g. a bubble's tail.
  final double overhang;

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
              clipper: overhang == 0 ? null : TikumOverhangClipper(overhang),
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

/// A short text with counts in it ("8/10", "8 of 10 joined", a badge's
/// "3") whose numbers roll digit by digit when it changes (medium, enter).
/// Only the digits that changed roll: up, the new digit coming from below,
/// when their number grew, and down when it shrank. A number that gains or
/// loses a digit widens or narrows with it. Everything else ("/", spaces,
/// words) holds still. Digits are tabular, so the width doesn't jump from
/// one count to the next.
///
/// Numbers pair up in order, so a text whose count of numbers changed
/// ("3 spots left" to "No spots left.") switches at once, as does every
/// change under reduced motion. At rest it is one plain [Text].
class TikumCountTicker extends StatefulWidget {
  const TikumCountTicker(this.text, {super.key, this.style, this.textAlign});

  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;

  @override
  State<TikumCountTicker> createState() => _TikumCountTickerState();
}

class _TikumCountTickerState extends State<TikumCountTicker>
    with SingleTickerProviderStateMixin {
  late final AnimationController _roll = AnimationController(
    vsync: this,
    value: 1,
  );

  /// The parts of the roll to [TikumCountTicker.text]; null at rest.
  List<_TickerPart>? _parts;

  @override
  void didUpdateWidget(TikumCountTicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text == oldWidget.text) return;
    // A change mid-roll rolls on from the text it was rolling to.
    final parts = _TickerPart.between(oldWidget.text, widget.text);
    final duration = TikumMotion.of(context, TikumMotion.medium);
    if (parts == null || duration == Duration.zero) {
      _parts = null;
      _roll.value = 1;
      return;
    }
    _parts = parts;
    _roll
      ..duration = duration
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _roll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = widget.style ?? const TextStyle();
    final style = base.copyWith(
      fontFeatures: [...?base.fontFeatures, const FontFeature.tabularFigures()],
    );
    return AnimatedBuilder(
      animation: _roll,
      builder: (context, _) {
        final parts = _parts;
        if (parts == null || !_roll.isAnimating) {
          return Text(widget.text, style: style, textAlign: widget.textAlign);
        }
        final t = TikumMotion.enter.transform(_roll.value);
        return Text.rich(
          TextSpan(
            children: [
              for (final part in parts)
                if (part.from case final from?)
                  WidgetSpan(
                    alignment: PlaceholderAlignment.baseline,
                    baseline: TextBaseline.alphabetic,
                    child: _RollingDigit(
                      from: from,
                      to: part.text,
                      up: part.up,
                      t: t,
                      style: style,
                    ),
                  )
                else
                  TextSpan(text: part.text),
            ],
          ),
          style: style,
          textAlign: widget.textAlign,
          // Read as the new text, not digit by digit.
          semanticsLabel: widget.text,
        );
      },
    );
  }
}

/// A piece of a [TikumCountTicker] roll: [text] holding still, or one digit
/// place rolling [from] one digit to [text] ('' where the number has no
/// digit at that place, before or after).
class _TickerPart {
  const _TickerPart.still(this.text) : from = null, up = true;
  const _TickerPart.roll(String this.from, this.text, {required this.up});

  final String text;
  final String? from;

  /// Whether the number this digit belongs to grew.
  final bool up;

  static final _runs = RegExp(r'\d+|\D+');

  static bool _isNumber(String run) {
    final c = run.codeUnitAt(0) - 0x30;
    return c >= 0 && c <= 9;
  }

  /// Compares two numbers written in digits, of any length.
  static int _compare(String a, String b) {
    String trim(String s) => s.replaceFirst(RegExp('^0+'), '');
    final x = trim(a), y = trim(b);
    return x.length != y.length ? x.length - y.length : x.compareTo(y);
  }

  /// The parts from [before] to [after]: their numbers pair up in order,
  /// each lined up by its last digit. Null when nothing would roll, or
  /// when the two don't have as many numbers.
  static List<_TickerPart>? between(String before, String after) {
    List<String> runs(String s) => [for (final m in _runs.allMatches(s)) m[0]!];
    final old = [
      for (final r in runs(before))
        if (_isNumber(r)) r,
    ];
    final next = runs(after);
    if (old.length != next.where(_isNumber).length) return null;
    final parts = <_TickerPart>[];
    final still = StringBuffer();
    void flush() {
      if (still.isEmpty) return;
      parts.add(_TickerPart.still(still.toString()));
      still.clear();
    }

    var n = 0;
    for (final run in next) {
      if (!_isNumber(run)) {
        still.write(run);
        continue;
      }
      final was = old[n++];
      final up = _compare(run, was) >= 0;
      final places = math.max(run.length, was.length);
      // A space where the shorter number has no digit.
      final from = was.padLeft(places), to = run.padLeft(places);
      for (var i = 0; i < places; i++) {
        if (from[i] == to[i]) {
          still.write(to[i]);
        } else {
          flush();
          parts.add(_TickerPart.roll(from[i].trim(), to[i].trim(), up: up));
        }
      }
    }
    flush();
    return parts.any((p) => p.from != null) ? parts : null;
  }
}

/// One digit place of a [TikumCountTicker] mid-roll, [t] of the way (eased):
/// [from] leaves and [to] arrives, upwards when [up], inside the place's
/// own line box. A place that comes or goes grows or narrows with it.
class _RollingDigit extends StatelessWidget {
  const _RollingDigit({
    required this.from,
    required this.to,
    required this.up,
    required this.t,
    required this.style,
  });

  final String from, to;
  final bool up;
  final double t;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final travel = up ? 1.0 : -1.0;
    // The span around this already scales it with the text.
    Widget digit(String d, double dy, double opacity) => FractionalTranslation(
      translation: Offset(0, dy),
      child: Opacity(
        opacity: opacity,
        child: Text(d, style: style, textScaler: TextScaler.noScaling),
      ),
    );
    return ClipRect(
      child: Align(
        widthFactor: from.isEmpty
            ? t
            : to.isEmpty
            ? 1 - t
            : 1,
        heightFactor: 1,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (from.isNotEmpty) digit(from, -travel * t, 1 - t),
            if (to.isNotEmpty) digit(to, travel * (1 - t), t),
          ],
        ),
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
      reverseDuration: TikumMotion.exitOf(context, TikumMotion.short),
      switchInCurve: TikumMotion.fade,
      switchOutCurve: TikumMotion.fadeAway,
      layoutBuilder: (current, previous) =>
          Stack(alignment: alignment, children: [...previous, ?current]),
      transitionBuilder: (child, animation) {
        final incoming = child.key == key;
        final from = incoming ? rise : -rise;
        final move = incoming ? TikumMotion.enter : TikumMotion.exit.flipped;
        return FadeTransition(
          opacity: animation,
          child: AnimatedBuilder(
            animation: animation,
            child: child,
            builder: (context, child) => Transform.translate(
              offset: Offset(0, from * (1 - move.transform(animation.value))),
              child: child,
            ),
          ),
        );
      },
      child: KeyedSubtree(key: key, child: child),
    );
  }
}

/// Builds with `flashing` true for [TikumMotion.changeFlash] after [value] changes (never
/// on the first build), so a picker can tint its border when its value
/// moves (e.g. End after picking Start). Nothing moves, so reduced motion
/// shows it as long.
class TikumChangeFlash extends StatefulWidget {
  const TikumChangeFlash({
    super.key,
    required this.value,
    required this.builder,
  });

  final Object? value;
  final Widget Function(BuildContext context, bool flashing) builder;

  /// The tint: the accent.
  static Color tintOf(BuildContext context) => context.colors.accent;

  @override
  State<TikumChangeFlash> createState() => _TikumChangeFlashState();
}

class _TikumChangeFlashState extends State<TikumChangeFlash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flash = AnimationController(
    vsync: this,
    duration: TikumMotion.changeFlash,
    animationBehavior: AnimationBehavior.preserve,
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
      switchInCurve: TikumMotion.fade,
      switchOutCurve: TikumMotion.fadeAway,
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
        // The leaving side runs its animation backwards.
        final move = entering ? TikumMotion.enter : TikumMotion.exit.flipped;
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
                ).chain(CurveTween(curve: move)).animate(animation),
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

  @override
  State<TikumRowFlash> createState() => _TikumRowFlashState();
}

class _TikumRowFlashState extends State<TikumRowFlash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flash = AnimationController(
    vsync: this,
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
    if (oldWidget.value == null || widget.value == oldWidget.value) return;
    final duration = TikumMotion.of(context, TikumMotion.highlight);
    if (duration == Duration.zero) return;
    _flash
      ..duration = duration
      ..forward(from: 0);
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

  @override
  State<TikumPulse> createState() => _TikumPulseState();
}

class _TikumPulseState extends State<TikumPulse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ring = AnimationController(
    vsync: this,
    value: 1,
  );

  @override
  void didUpdateWidget(TikumPulse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.on || oldWidget.on) return;
    final duration = TikumMotion.of(context, TikumMotion.pulse);
    if (duration == Duration.zero) return;
    _ring
      ..duration = duration
      ..forward(from: 0);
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
    final grown = _reach * TikumMotion.enter.transform(progress.value);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        (Offset.zero & size).inflate(grown),
        Radius.circular(radius + grown),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color.withValues(alpha: 0.9 * (1 - progress.value)),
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

  static const _maxIndex = 4;

  @override
  Widget build(BuildContext context) {
    final reduced = TikumMotion.reduced(context);
    final delay = TikumMotion.stagger * math.min(math.max(index, 0), _maxIndex);
    final total = delay + TikumMotion.medium;
    return TweenAnimationBuilder<double>(
      // Only a change of `end` replays the animation, so rebuilds don't.
      tween: Tween(begin: reduced ? 1.0 : 0.0, end: 1.0),
      duration: TikumMotion.of(context, total),
      curve: Interval(
        delay.inMicroseconds / total.inMicroseconds,
        1,
        curve: TikumMotion.fade,
      ),
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, rise * (1 - TikumMotion.enter.transform(t))),
          child: child,
        ),
      ),
    );
  }
}

/// Whether a list still owes its first-load fade ([FirstLoadFadeIn]). Held
/// in the screen's state; [shown] is called from the list's data build, so
/// only children that mount up to the end of that frame fade in.
class FirstLoadReveal {
  /// [animate] false for a list that is on screen with its rows already (a
  /// tab switched to after they loaded, which slides in instead).
  FirstLoadReveal({bool animate = true}) : _revealed = !animate;

  bool _revealed;
  bool _scheduled = false;

  /// True until the frame of the first data build has ended.
  bool get animate => !_revealed;

  /// The list has data on screen: stop fading children in after this frame.
  void shown() {
    if (_revealed || _scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _revealed = true);
  }
}

/// A child of a list that loads. When it mounts during the list's first
/// data build ([FirstLoadReveal]) it fades in over its skeleton (a
/// [TikumHandoff] that doesn't fade its child), in place, [index] * 40 ms
/// after the first ([TikumStaggeredFadeIn]; from the fifth on, together
/// with the fifth). Whether to fade is decided once, as the child mounts,
/// so a rebuild mid-fade lets it finish, and a child that mounts later (a
/// refresh, the next page, a new row, scrolled back into view) shows at
/// once.
///
/// A keyed [child] gives the wrapper a key of its own made from it, so the
/// row keeps its place and state when rows move, and can stand in a
/// [TikumAnimatedColumn]: there the first rows don't grow in and later
/// ones don't fade, so a row has one entrance either way.
class FirstLoadFadeIn extends StatefulWidget {
  FirstLoadFadeIn({
    required this.index,
    required this.reveal,
    required this.child,
  }) : super(key: child.key == null ? null : ValueKey<Key>(child.key!));

  /// How many [wrap] fades.
  static const count = 5;

  /// [child], wrapped when it is one of the first [count]: for lists of
  /// tall children, where the rest start below the fold.
  static Widget wrap(
    int index, {
    required FirstLoadReveal reveal,
    required Widget child,
  }) => index < count
      ? FirstLoadFadeIn(index: index, reveal: reveal, child: child)
      : child;

  final int index;
  final FirstLoadReveal reveal;
  final Widget child;

  @override
  State<FirstLoadFadeIn> createState() => _FirstLoadFadeInState();
}

class _FirstLoadFadeInState extends State<FirstLoadFadeIn> {
  late final bool _animate = widget.reveal.animate;

  @override
  Widget build(BuildContext context) => _animate
      ? TikumStaggeredFadeIn(index: widget.index, rise: 0, child: widget.child)
      : widget.child;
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
    this.filter,
  });

  /// Every child must have a non-null, unique [Key].
  final List<Widget> children;

  /// What [children] are filtered by (a search). When it changes they are
  /// replaced at once, without folding or sliding, and those that stay keep
  /// their state.
  final Object? filter;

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
    final filtered = widget.filter != oldWidget.filter;
    final reduced = TikumMotion.reduced(context) || filtered;
    final before = reduced ? null : _positions();
    final oldIndex = {for (var i = 0; i < _slots.length; i++) _slots[i].key: i};
    _sync(grow: !reduced, fold: !filtered);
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
  /// the kept slot that preceded them, unless they don't [fold].
  void _sync({required bool grow, required bool fold}) {
    final byKey = {for (final s in _slots) s.key: s};
    final newKeys = {for (final c in widget.children) c.key!};
    final leading = <_SlotData>[];
    final after = <Key, List<_SlotData>>{};
    Key? anchor;
    for (final s in _slots) {
      if (newKeys.contains(s.key)) {
        anchor = s.key;
      } else if (fold && _leave(s)) {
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
    final controller = AnimationController(
      vsync: this,
      duration: hold,
      // Time to read, not motion: a normal controller runs at 5% of its
      // length with the phone's animations off.
      animationBehavior: AnimationBehavior.preserve,
    );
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
