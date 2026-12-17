import 'package:material_ui/material_ui.dart';

import '../motion.dart';

/// Uncovers [child] from the part [from] of it (a button, a search bar) to
/// all of it as [animation] runs from 0 to 1, and back: what opened grows
/// out of what was tapped. Only clips, so [child] never moves. Under
/// reduced motion it fades instead.
class TikumGrowClip extends StatelessWidget {
  const TikumGrowClip({
    super.key,
    required this.animation,
    required this.from,
    this.radius = 22,
    required this.child,
  });

  final Animation<double> animation;

  /// The tapped part, in [child]'s coordinates, for its size.
  final Rect Function(Size size) from;

  /// The corner radius of [from].
  final double radius;
  final Widget child;

  /// [animation]'s progress with the app's curves: enter on the way in,
  /// exit on the way out.
  static double progressOf(Animation<double> animation) =>
      animation.status == AnimationStatus.reverse
      ? TikumMotion.exit.flipped.transform(animation.value)
      : TikumMotion.enter.transform(animation.value);

  @override
  Widget build(BuildContext context) {
    if (TikumMotion.reduced(context)) {
      return FadeTransition(opacity: animation, child: child);
    }
    return ClipRRect(
      clipper: _GrowClipper(animation, from, radius),
      child: FadeTransition(
        // The first moment blends the new surface into what was there.
        opacity: animation.drive(CurveTween(curve: const Interval(0, 0.25))),
        child: child,
      ),
    );
  }
}

class _GrowClipper extends CustomClipper<RRect> {
  _GrowClipper(this.animation, this.from, this.radius)
    : super(reclip: animation);

  final Animation<double> animation;
  final Rect Function(Size size) from;
  final double radius;

  @override
  RRect getClip(Size size) {
    final t = TikumGrowClip.progressOf(animation);
    return RRect.fromRectAndRadius(
      Rect.lerp(from(size), Offset.zero & size, t)!,
      Radius.circular(radius * (1 - t)),
    );
  }

  @override
  bool shouldReclip(_GrowClipper oldClipper) =>
      oldClipper.animation != animation || oldClipper.radius != radius;
}
