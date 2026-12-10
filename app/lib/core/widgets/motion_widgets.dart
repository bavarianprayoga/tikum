import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../motion.dart';

/// Folds [child] away (height → 0 and fade) when [collapsed]; grows it back
/// when false. The child stays mounted, so its state survives; while
/// collapsed it takes no taps and is hidden from screen readers.
class TikumCollapsible extends StatelessWidget {
  const TikumCollapsible({
    super.key,
    required this.collapsed,
    required this.child,
  });

  final bool collapsed;
  final Widget child;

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

/// Fades [child] in from 8 px below once, on first build, after
/// index * 40 ms (index capped at 4).
class TikumStaggeredFadeIn extends StatelessWidget {
  const TikumStaggeredFadeIn({
    super.key,
    required this.index,
    required this.child,
  });

  final int index;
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
          offset: Offset(0, 8 * (1 - t)),
          child: child,
        ),
      ),
    );
  }
}
