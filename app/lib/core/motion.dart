import 'package:material_ui/material_ui.dart';

/// The app's motion vocabulary: durations, curves and the reduced-motion
/// switch. Widgets read their timing through [of], [fadeOf] and [exitOf] so
/// the phone's "remove animations" setting is honoured everywhere.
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

  /// Things arriving on screen (emphasized decelerate).
  static const Curve enter = Cubic(0.05, 0.7, 0.1, 1.0);

  /// Things leaving the screen (emphasized accelerate).
  static const Curve exit = Cubic(0.3, 0.0, 0.8, 0.15);

  /// Things moving within the screen.
  static const Curve standard = Cubic(0.2, 0.0, 0.0, 1.0);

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
