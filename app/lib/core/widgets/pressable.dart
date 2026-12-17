import 'package:material_ui/material_ui.dart';

import '../motion.dart';

/// How far a finger may travel before the press counts as a drag (Flutter's
/// kTouchSlop).
const double _touchSlop = 18;

/// Sinks [child] to [scale] while a finger is on it (#7).
///
/// Only listens to raw pointer events, so the child's own InkWell or
/// GestureDetector still receives the tap. The press is released on pointer
/// up, on cancel, and as soon as the finger travels past the touch slop (a
/// scroll, not a tap). Under reduced motion the scale changes in one frame.
class TikumPressable extends StatelessWidget {
  const TikumPressable({
    super.key,
    required this.child,
    this.scale = 0.98,
    this.enabled = true,
  });

  final Widget child;

  /// The scale while pressed.
  final double scale;

  /// When false the child never sinks (e.g. a card without onTap).
  final bool enabled;

  @override
  Widget build(BuildContext context) => TikumPressBuilder(
    enabled: enabled,
    child: child,
    builder: (context, pressed, child) => AnimatedScale(
      scale: pressed ? scale : 1,
      duration: TikumMotion.of(context, TikumMotion.press),
      curve: TikumMotion.standard,
      child: child,
    ),
  );
}

/// Builds with `pressed` true while a finger is on it, by the rules of
/// [TikumPressable]: raw pointer events only, released past the touch slop.
class TikumPressBuilder extends StatefulWidget {
  const TikumPressBuilder({
    super.key,
    required this.builder,
    this.enabled = true,
    this.child,
  });

  final ValueWidgetBuilder<bool> builder;

  /// When false it never reads as pressed.
  final bool enabled;
  final Widget? child;

  @override
  State<TikumPressBuilder> createState() => _TikumPressBuilderState();
}

class _TikumPressBuilderState extends State<TikumPressBuilder> {
  /// Pointers currently down on the child, with where each went down.
  final _downAt = <int, Offset>{};

  bool get _pressed => widget.enabled && _downAt.isNotEmpty;

  void _update(VoidCallback change) {
    final was = _pressed;
    change();
    if (was != _pressed) setState(() {});
  }

  @override
  void didUpdateWidget(TikumPressBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _downAt.clear();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (e) {
        if (!widget.enabled) return;
        _update(() => _downAt[e.pointer] = e.position);
      },
      onPointerMove: (e) {
        final start = _downAt[e.pointer];
        if (start == null) return;
        if ((e.position - start).distance > _touchSlop) {
          _update(() => _downAt.remove(e.pointer));
        }
      },
      onPointerUp: (e) => _update(() => _downAt.remove(e.pointer)),
      onPointerCancel: (e) => _update(() => _downAt.remove(e.pointer)),
      child: widget.builder(context, _pressed, widget.child),
    );
  }
}
