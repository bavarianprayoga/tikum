import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'widgets/grow_clip.dart' show TikumGrowClip;

/// Keeps a page clear of the camera cutout and a navigation bar at the sides
/// (a phone in landscape). Around each page and not the whole app, so the
/// photo viewer and the scrims of sheets and dialogs reach the edges. A phone
/// held upright has neither, so nothing moves there.
class TikumSideInsets extends StatelessWidget {
  const TikumSideInsets({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final sides = media.padding.copyWith(top: 0, bottom: 0);
    return Padding(
      padding: sides,
      child: MediaQuery(
        data: media
            .removePadding(removeLeft: true, removeRight: true)
            .copyWith(size: sides.deflateSize(media.size)),
        child: child,
      ),
    );
  }
}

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
  child: TikumSideInsets(child: child),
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
  Duration duration = TikumMotion.fadeThrough,
}) {
  final length = TikumMotion.of(context, duration);
  return CustomTransitionPage<void>(
    key: key,
    child: TikumSideInsets(child: child),
    transitionDuration: length,
    reverseTransitionDuration: length,
    transitionsBuilder: _fadeThrough,
  );
}

/// A screen that opens out of something on the one below it and animates
/// itself with its route's animation ([TikumGrowClip]): long in, medium
/// out. With [overlay] the screen below stays in view, under a scrim of
/// [child]'s own, which also keeps its content clear of the sides.
CustomTransitionPage<void> tikumGrowPage(
  BuildContext context, {
  required LocalKey key,
  required Widget child,
  bool overlay = false,
}) => CustomTransitionPage<void>(
  key: key,
  child: overlay ? child : TikumSideInsets(child: child),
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
    // Even ([TikumMotion.fade]), as only the rise is curved.
    opacity: widget.animation,
    child: SlideTransition(position: _curved.drive(_rise), child: widget.child),
  );
}

/// Set by [fadeInHomeOnce]; [takeHomeFadeIn] reads and clears it.
var _homeFadesIn = false;

/// Onboarding calls this just before it goes Home: the shell then fades in
/// over [TikumMotion.signature] instead of the usual fade-through.
void fadeInHomeOnce() => _homeFadesIn = true;

/// Whether the shell's next page fades in: true once per [fadeInHomeOnce].
bool takeHomeFadeIn() {
  final fadesIn = _homeFadesIn;
  _homeFadesIn = false;
  return fadesIn;
}
