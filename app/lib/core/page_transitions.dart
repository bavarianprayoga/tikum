import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'widgets/grow_clip.dart' show TikumGrowClip;

/// A fade-through's whole length: 90 ms for the old screen to go under the
/// canvas, then 210 ms for the new one to fade and scale in.
const fadeThroughDuration = Duration(milliseconds: 300);

/// The part of a fade-through spent covering the old screen (90 of 300 ms).
const _coverPart = 0.3;

/// A screen that opens like a sheet (Create, Edit): it rises 8% of its
/// height and fades in (long, enter) and leaves the same way (medium,
/// exit). No motion when reduced.
CustomTransitionPage<void> tikumSheetPage(
  BuildContext context, {
  required LocalKey key,
  required Widget child,
}) => CustomTransitionPage<void>(
  key: key,
  child: child,
  transitionDuration: TikumMotion.of(context, TikumMotion.long),
  reverseTransitionDuration: TikumMotion.of(context, TikumMotion.medium),
  transitionsBuilder: (context, animation, secondaryAnimation, child) =>
      _SheetTransition(animation: animation, child: child),
);

/// A screen that replaces another with a fade-through (sign-in, sign-up,
/// onboarding): the canvas covers the old screen, then the new one fades
/// in while it scales 0.98 → 1. [duration] is the whole length; zero when
/// reduced.
CustomTransitionPage<void> tikumFadeThroughPage(
  BuildContext context, {
  required LocalKey key,
  required Widget child,
  Duration duration = fadeThroughDuration,
}) {
  final length = TikumMotion.of(context, duration);
  return CustomTransitionPage<void>(
    key: key,
    child: child,
    transitionDuration: length,
    reverseTransitionDuration: length,
    transitionsBuilder: _fadeThrough,
  );
}

/// A screen that opens out of something on the one below it and animates
/// itself with its route's animation ([TikumGrowClip]): long in, medium
/// out. With [overlay] the screen below stays in view.
CustomTransitionPage<void> tikumGrowPage(
  BuildContext context, {
  required LocalKey key,
  required Widget child,
  bool overlay = false,
}) => CustomTransitionPage<void>(
  key: key,
  child: child,
  opaque: !overlay,
  transitionDuration: TikumMotion.fadeOf(context, TikumMotion.long),
  reverseTransitionDuration: TikumMotion.fadeOf(context, TikumMotion.medium),
  transitionsBuilder: (context, animation, secondaryAnimation, child) => child,
);

final _coverIn = CurveTween(curve: const Interval(0, _coverPart));
final _childIn = CurveTween(curve: const Interval(_coverPart, 1));
final _scaleIn = Tween<double>(begin: 0.98, end: 1).chain(
  CurveTween(curve: const Interval(_coverPart, 1, curve: TikumMotion.enter)),
);

Widget _fadeThrough(
  BuildContext context,
  Animation<double> animation,
  Animation<double> secondaryAnimation,
  Widget child,
) {
  // Popping runs the same steps backwards: the screen fades out, then the
  // canvas uncovers the one below.
  return FadeTransition(
    opacity: animation.drive(_coverIn),
    child: ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: FadeTransition(
        opacity: animation.drive(_childIn),
        child: ScaleTransition(scale: animation.drive(_scaleIn), child: child),
      ),
    ),
  );
}

class _SheetTransition extends StatefulWidget {
  const _SheetTransition({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  State<_SheetTransition> createState() => _SheetTransitionState();
}

class _SheetTransitionState extends State<_SheetTransition> {
  static final _rise = Tween<Offset>(
    begin: const Offset(0, 0.08),
    end: Offset.zero,
  );

  late CurvedAnimation _curved = _curve(widget.animation);

  // The exit curve accelerates as the screen leaves: flipped, because a
  // reverse curve runs from 1 to 0.
  static CurvedAnimation _curve(Animation<double> parent) => CurvedAnimation(
    parent: parent,
    curve: TikumMotion.enter,
    reverseCurve: TikumMotion.exit.flipped,
  );

  @override
  void didUpdateWidget(_SheetTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      _curved.dispose();
      _curved = _curve(widget.animation);
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _curved,
    child: SlideTransition(position: _curved.drive(_rise), child: widget.child),
  );
}
