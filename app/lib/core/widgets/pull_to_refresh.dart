import 'package:material_ui/material_ui.dart';

import '../api/tikum_api.dart' show TikumApiException, genericErrorMessage;
import '../haptics.dart';
import '../motion.dart';
import '../theme.dart';
import 'feedback.dart' show showTikumToast;

/// The indicator stays on the canvas while the scrollable uncovers it. A
/// toast says when [onRefresh] fails.
class TikumPullToRefresh extends StatefulWidget {
  const TikumPullToRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    this.hasContent = true,
  });
  final Future<void> Function() onRefresh;

  /// False while [child] shows its own error state (or nothing yet): that
  /// says a failed refresh, so there is no toast.
  final bool hasContent;
  final Widget child;
  @override
  State<TikumPullToRefresh> createState() => _PullState();
}

class _PullState extends State<TikumPullToRefresh>
    with SingleTickerProviderStateMixin {
  late final _offset = AnimationController.unbounded(vsync: this);
  double _pull = 0;
  bool _running = false;
  bool get _armed => _pull >= 110;

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  void _drag(double delta) {
    final armed = _armed;
    setState(() => _pull = (_pull + delta).clamp(0, double.infinity));
    if (!armed && _armed) TikumHaptics.tick();
    _offset.value = _offsetFor(_pull);
  }

  /// How far the list moves for a [pull]: less and less as it goes on.
  static double _offsetFor(double pull) =>
      180 * (1 - 1 / (pull * .8 / 180 + 1));

  /// The pull that puts the list at [offset]: the inverse of [_offsetFor].
  static double _pullFor(double offset) =>
      offset <= 0 ? 0 : 225 * offset / (180 - offset.clamp(0, 179));

  /// How fast the list moves for a finger moving at [speed] after [pull].
  static double _speedAt(double pull, double speed) {
    final k = pull * .8 / 180 + 1;
    return speed * .8 / (k * k);
  }

  /// A finger lands while the list is still settling: it catches the list
  /// where it is, and the next drag goes on from there.
  void _catch(PointerDownEvent _) {
    if (_running || !_offset.isAnimating) return;
    _offset.stop();
    setState(() => _pull = _pullFor(_offset.value));
  }

  /// A caught list the finger let go of without dragging goes back.
  void _letGo(PointerEvent _) {
    if (_running || _pull == 0 || _dragging) return;
    _release();
  }

  // Spend the return drag on the gap before moving any list contents.
  double _giveBack(double delta) {
    if (delta >= 0 || _pull == 0 || _running) return delta;
    final rest = delta + _pull;
    _drag(delta);
    return rest < 0 ? rest : 0;
  }

  void _settle(double target, [double velocity = 0]) =>
      TikumMotion.springTo(context, _offset, target, velocity: velocity);

  /// The finger let go, moving down at [speed] px/s.
  Future<void> _release([double speed = 0]) async {
    final refresh = _armed;
    final velocity = _speedAt(_pull, speed);
    setState(() {
      _running = refresh;
      _pull = 0;
    });
    _settle(refresh ? 56 : 0, velocity);
    if (!refresh) return;
    try {
      await widget.onRefresh();
    } catch (e) {
      // Once the list has shown what came of it: it keeps the old content,
      // which would pass for new, or shows its error state.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.hasContent) return;
        showTikumToast(
          context,
          e is TikumApiException ? e.message : genericErrorMessage,
        );
      });
    } finally {
      if (mounted) {
        setState(() => _running = false);
        _settle(0);
      }
    }
  }

  /// A finger is dragging the list.
  bool _dragging = false;

  bool _scroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollStartNotification) _dragging = n.dragDetails != null;
    if (n is ScrollEndNotification) _dragging = false;
    if (_running) return false;
    if (n is OverscrollNotification &&
        n.dragDetails != null &&
        n.overscroll < 0 &&
        n.metrics.extentBefore == 0) {
      _drag(-n.overscroll);
    } else if (_pull > 0 &&
        (n is ScrollEndNotification ||
            n is ScrollUpdateNotification && n.dragDetails == null ||
            n is OverscrollNotification && n.dragDetails == null)) {
      _dragging = false;
      _release(
        n is ScrollEndNotification
            ? n.dragDetails?.velocity.pixelsPerSecond.dy ?? 0
            : 0,
      );
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final reduced = TikumMotion.reduced(context);
    return Listener(
      onPointerDown: _catch,
      onPointerUp: _letGo,
      onPointerCancel: _letGo,
      child: NotificationListener<OverscrollIndicatorNotification>(
        onNotification: (n) {
          if (n.depth == 0 && n.leading) n.disallowIndicator();
          return false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: _scroll,
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned(
                  top: 17,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Semantics(
                      liveRegion: _running,
                      label: _running ? 'Refreshing' : null,
                      excludeSemantics: true,
                      child: AnimatedScale(
                        scale: _armed && !reduced ? 1.15 : 1,
                        duration: TikumMotion.of(context, TikumMotion.short),
                        child: SizedBox.square(
                          dimension: 22,
                          child: CircularProgressIndicator(
                            color: context.colors.accent,
                            strokeWidth: 2,
                            value: _running
                                ? (reduced ? 1 : null)
                                : (_pull / 110).clamp(0, 1),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                AnimatedBuilder(
                  animation: _offset,
                  builder: (context, child) => Transform.translate(
                    offset: Offset(0, _offset.value),
                    child: child,
                  ),
                  child: ColoredBox(
                    color: context.colors.canvas,
                    child: ScrollConfiguration(
                      behavior: _PullBehavior(_giveBack),
                      child: widget.child,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PullBehavior extends MaterialScrollBehavior {
  const _PullBehavior(this.giveBack);
  final double Function(double) giveBack;
  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      _PullPhysics(giveBack, parent: super.getScrollPhysics(context));
}

class _PullPhysics extends ClampingScrollPhysics {
  const _PullPhysics(this.giveBack, {super.parent});
  final double Function(double) giveBack;
  @override
  _PullPhysics applyTo(ScrollPhysics? ancestor) =>
      _PullPhysics(giveBack, parent: buildParent(ancestor));
  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) =>
      position.axis == Axis.vertical ? giveBack(offset) : offset;
}
