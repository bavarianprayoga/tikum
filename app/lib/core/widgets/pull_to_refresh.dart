import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../theme.dart';

/// The indicator stays on the canvas while the scrollable uncovers it.
class TikumPullToRefresh extends StatefulWidget {
  const TikumPullToRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
  });
  final Future<void> Function() onRefresh;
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
    if (!armed && _armed) HapticFeedback.selectionClick();
    _offset.value = 180 * (1 - 1 / (_pull * .8 / 180 + 1));
  }

  // Spend the return drag on the gap before moving any list contents.
  double _giveBack(double delta) {
    if (delta >= 0 || _pull == 0 || _running) return delta;
    final rest = delta + _pull;
    _drag(delta);
    return rest < 0 ? rest : 0;
  }

  void _settle(double target) {
    _offset.animateTo(
      target,
      duration: TikumMotion.of(context, TikumMotion.medium),
      curve: TikumMotion.enter,
    );
  }

  Future<void> _release() async {
    final refresh = _armed;
    setState(() {
      _running = refresh;
      _pull = 0;
    });
    _settle(refresh ? 56 : 0);
    if (!refresh) return;
    try {
      await widget.onRefresh();
    } catch (_) {
      // The list's provider owns its error state.
    } finally {
      if (mounted) {
        setState(() => _running = false);
        _settle(0);
      }
    }
  }

  bool _scroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical || _running) {
      return false;
    }
    if (n is OverscrollNotification &&
        n.dragDetails != null &&
        n.overscroll < 0 &&
        n.metrics.extentBefore == 0) {
      _drag(-n.overscroll);
    } else if (_pull > 0 &&
        (n is ScrollEndNotification ||
            n is ScrollUpdateNotification && n.dragDetails == null ||
            n is OverscrollNotification && n.dragDetails == null)) {
      _release();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final reduced = TikumMotion.reduced(context);
    return NotificationListener<OverscrollIndicatorNotification>(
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
