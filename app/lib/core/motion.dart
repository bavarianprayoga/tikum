import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

/// The app's motion vocabulary: durations, curves, springs and the
/// reduced-motion switch. Widgets read their timing through [of], [fadeOf]
/// and [exitOf], and run springs through [springTo], so the phone's "remove
/// animations" setting is honoured everywhere.
abstract final class TikumMotion {
  /// Press feedback (a card sinking under the finger).
  static const press = Duration(milliseconds: 100);

  /// Small state changes (a colour, a check icon, a badge).
  static const short = Duration(milliseconds: 150);

  /// Switches, lists and sheets (a segment pill, the tab indicator).
  static const medium = Duration(milliseconds: 250);

  /// Layout and screen changes (the tab fade-through).
  static const long = Duration(milliseconds: 350);

  /// The one signature moment of a flow.
  static const signature = Duration(milliseconds: 450);

  /// A new ticket feeding out like a printed one, once, after Create.
  static const printOut = Duration(milliseconds: 770);

  /// How long a button shows its check before the screen moves on.
  static const doneHold = Duration(milliseconds: 200);

  /// How long a destructive button has to be held.
  static const hold = Duration(milliseconds: 1200);

  /// An icon shaking for something unread.
  static const shake = Duration(milliseconds: 700);

  /// A meeting spot setting itself up on an empty screen.
  static const scene = Duration(milliseconds: 800);

  /// Fading between two screen states, such as categories and results.
  static const crossFade = Duration(milliseconds: 200);

  /// Cover the previous screen, then reveal the next one.
  static const fadeThrough = Duration(milliseconds: 300);

  /// First phase of the fade-through, before the next tab appears.
  static const tabFadeOut = Duration(milliseconds: 90);

  /// Delay between successive rows or parts of a menu appearing.
  static const stagger = Duration(milliseconds: 40);

  /// Five skeleton rows fading in sequence, four steps apart in total.
  static final handoff = medium + stagger * 4;

  /// One complete sweep across a skeleton.
  static const shimmer = Duration(milliseconds: 1300);

  /// Gap between successive emoji in the message focus bar.
  static const emojiStep = Duration(milliseconds: 25);

  /// Arc from the reaction bar to the message.
  static const reactionFlight = Duration(milliseconds: 420);

  /// A reaction chip overshoots and settles after landing.
  static const reactionPop = Duration(milliseconds: 320);

  /// A picker border lights up while its value changes.
  static const changeFlash = Duration(milliseconds: 400);

  /// A saved row fades back or a quoted message pulses twice.
  static const highlight = Duration(milliseconds: 900);

  /// A single expanding ring around a selection.
  static const pulse = Duration(milliseconds: 500);

  /// Things arriving on screen (emphasized decelerate).
  static const Curve enter = Cubic(0.05, 0.7, 0.1, 1.0);

  /// Things leaving the screen (emphasized accelerate).
  static const Curve exit = Cubic(0.3, 0.0, 0.8, 0.15);

  /// Things moving within the screen.
  static const Curve standard = Cubic(0.2, 0.0, 0.0, 1.0);

  /// Opacity of what arrives: even, so the fade is seen. [enter] covers half
  /// its way in the first frame, which suits a position or a size but makes
  /// a fade look like a cut.
  static const Curve fade = Curves.linear;

  /// Opacity of what leaves, as an AnimatedSwitcher.switchOutCurve (which
  /// runs from 1 back to 0): gone halfway through, so the old content and
  /// the new one never read on top of each other.
  static const Curve fadeAway = Interval(0.5, 1);

  /// What a finger lets go of (a swiped bubble, a pulled list, a stretched
  /// slider): settles fast, with at most a hint of overshoot, never bouncy.
  static final SpringDescription release = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 500,
    ratio: 0.85,
  );

  /// Small controls with a short travel (a switch thumb): stiffer, so it
  /// lands as quickly as a tap expects.
  static final SpringDescription snap = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 900,
    ratio: 0.9,
  );

  static const _maxReducedFade = Duration(milliseconds: 100);

  /// True when the phone asks for less motion.
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// [d] for spatial motion (slide, scale, rotate, size); zero when reduced.
  static Duration of(BuildContext context, Duration d) =>
      reduced(context) ? Duration.zero : d;

  /// [d] for a fade; at most 100 ms when reduced.
  static Duration fadeOf(BuildContext context, Duration d) =>
      reduced(context) && d > _maxReducedFade ? _maxReducedFade : d;

  /// The exit of a motion that enters in [d]: 70% of it, zero when reduced.
  static Duration exitOf(BuildContext context, Duration d) =>
      of(context, d * 0.7);

  /// Runs [controller] from where it is to [target] on [spring] ([release]
  /// by default), starting at [velocity]: the finger's speed as it let go,
  /// in the controller's units per second. It ends exactly on [target].
  ///
  /// Reduced motion jumps straight to [target]. The spring stops as soon
  /// as something else drives the controller: a new touch should call
  /// `stop()` or set its value, so the finger catches it mid-flight.
  static TickerFuture springTo(
    BuildContext context,
    AnimationController controller,
    double target, {
    double velocity = 0,
    SpringDescription? spring,
  }) {
    if (reduced(context) || (controller.value == target && velocity == 0)) {
      controller.value = target;
      return TickerFuture.complete();
    }
    return controller.animateWith(
      SpringSimulation(
        spring ?? release,
        controller.value,
        target,
        velocity,
        snapToEnd: true,
      ),
    );
  }
}

/// [AnimatedSize] that lays [child] out directly when [duration] is zero
/// (reduced motion): AnimatedSize asserts if a zero-length animation
/// restarts during layout.
class TikumAnimatedSize extends StatelessWidget {
  const TikumAnimatedSize({
    super.key,
    required this.duration,
    this.curve = Curves.linear,
    this.alignment = Alignment.center,
    required this.child,
  });

  final Duration duration;
  final Curve curve;
  final AlignmentGeometry alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (duration == Duration.zero) return child;
    return AnimatedSize(
      duration: duration,
      curve: curve,
      alignment: alignment,
      child: child,
    );
  }
}
