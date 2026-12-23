import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import 'motion_widgets.dart' show TikumTabSwitcher;

/// Shows [skeleton] while [child] is null, then turns it into [child] from
/// the top down: 250 ms per row, 40 ms apart for the first five rows, and
/// nothing moves. A [child] that is there from the start shows at once.
///
/// [solid] is for cards: their skeleton has the card's own surface, so it
/// stays whole until the card covers it, and the page never shows through.
/// An error has no surface: pass false for it, or its text reads on top of
/// the grey cards.
/// Under reduced motion both are one short crossfade.
class TikumHandoff extends StatefulWidget {
  const TikumHandoff({
    super.key,
    required this.skeleton,
    required this.child,
    this.solid = false,
    this.fadeChild = true,
  });

  final Widget skeleton;

  /// The content (or an error or empty state); null while it loads.
  final Widget? child;
  final bool solid;

  /// False when [child] fades its own parts in (FirstLoadFadeIn).
  final bool fadeChild;

  @override
  State<TikumHandoff> createState() => _TikumHandoffState();
}

class _TikumHandoffState extends State<TikumHandoff>
    with SingleTickerProviderStateMixin {
  /// Keeps the shimmer running when the skeleton moves behind the content.
  final _skeletonKey = GlobalKey(debugLabel: 'skeleton');

  late final AnimationController _turn = AnimationController(
    vsync: this,
    value: widget.child == null ? 0 : 1,
  )..addStatusListener(_onStatus);

  void _onStatus(AnimationStatus status) {
    // The skeleton is gone: take it out of the tree.
    if (status == AnimationStatus.completed && mounted) setState(() {});
  }

  @override
  void didUpdateWidget(TikumHandoff oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.child == null) {
      _turn.value = 0;
    } else if (oldWidget.child == null) {
      _turn
        ..duration = TikumMotion.fadeOf(context, TikumMotion.handoff)
        ..forward(from: 0);
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = TikumMotion.reduced(context);
    final child = widget.child;
    // As tall as it likes: it stands in for a page that scrolls.
    final skeleton = UnconstrainedBox(
      key: _skeletonKey,
      constrainedAxis: Axis.horizontal,
      alignment: Alignment.topCenter,
      clipBehavior: Clip.hardEdge,
      child: widget.skeleton,
    );
    return Stack(
      alignment: Alignment.topCenter,
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        if (child == null)
          skeleton
        else if (!_turn.isCompleted)
          // Behind the content, and no part of its size.
          Positioned(
            key: const ValueKey('leaving-skeleton'),
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: ExcludeSemantics(
                // The content may have the same Hero (a profile's photo).
                child: HeroMode(
                  enabled: false,
                  child: widget.solid
                      ? FadeTransition(
                          opacity: _turn.drive(
                            Tween(
                              begin: 1.0,
                              end: 0.0,
                            ).chain(CurveTween(curve: const Interval(0.6, 1))),
                          ),
                          child: skeleton,
                        )
                      : _Sweep(
                          progress: _turn,
                          leaving: true,
                          even: reduced,
                          child: skeleton,
                        ),
                ),
              ),
            ),
          ),
        if (child != null)
          _Sweep(
            key: const ValueKey('content'),
            progress: widget.fadeChild ? _turn : kAlwaysCompleteAnimation,
            even: reduced,
            child: child,
          ),
      ],
    );
  }
}

/// Fades its child in (or, [leaving], out) from the top down as [progress]
/// runs from 0 to 1; [even] fades it all at once. Paints it as is at 1.
class _Sweep extends SingleChildRenderObjectWidget {
  const _Sweep({
    super.key,
    required this.progress,
    this.leaving = false,
    required this.even,
    required Widget super.child,
  });

  final Animation<double> progress;
  final bool leaving;
  final bool even;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSweep(progress, leaving: leaving, even: even);

  @override
  void updateRenderObject(BuildContext context, _RenderSweep renderObject) {
    renderObject
      ..progress = progress
      ..leaving = leaving
      ..even = even;
  }
}

class _RenderSweep extends RenderProxyBox {
  _RenderSweep(this._progress, {required this.leaving, required this.even});

  bool leaving;
  bool even;

  Animation<double> get progress => _progress;
  Animation<double> _progress;
  set progress(Animation<double> value) {
    if (identical(value, _progress)) return;
    if (attached) _progress.removeListener(_changed);
    _progress = value;
    if (attached) _progress.addListener(_changed);
    _changed();
  }

  bool _masked = false;

  bool get _fading => _progress.value < 1;

  void _changed() {
    if (_masked != _fading) {
      _masked = _fading;
      markNeedsCompositingBitsUpdate();
    }
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _progress.addListener(_changed);
    _masked = _fading;
  }

  @override
  void detach() {
    _progress.removeListener(_changed);
    super.detach();
  }

  @override
  bool get alwaysNeedsCompositing => child != null && _masked;

  /// The rows the delay grows over, and how tall one is.
  static const double _delayed = 4 * 65;
  static const int _samples = 8;

  Shader _mask() {
    final t = _progress.value;
    final ms = t * TikumMotion.handoff.inMilliseconds;
    final step = TikumMotion.stagger.inMilliseconds;
    final fade = TikumMotion.medium.inMilliseconds;
    double shown(double y) =>
        even ? t : ((ms - y / 65 * step) / fade).clamp(0.0, 1.0);
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        for (var i = 0; i <= _samples; i++)
          Color.from(
            alpha: switch (shown(_delayed * i / _samples)) {
              final s => leaving ? 1 - s : s,
            },
            red: 1,
            green: 1,
            blue: 1,
          ),
      ],
    ).createShader(Rect.fromLTWH(0, 0, math.max(1, size.width), _delayed));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || !_masked) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    final mask = (layer as ShaderMaskLayer?) ?? ShaderMaskLayer();
    mask
      ..shader = _mask()
      ..maskRect = offset & size
      ..blendMode = BlendMode.dstIn;
    layer = mask;
    context.pushLayer(mask, super.paint, offset);
  }
}

/// The children of a list that loads, for a lazy [ListView]: the first
/// [head] turn from [skeleton] together ([TikumHandoff]), the rest build as
/// they scroll in. [children] is null while the list loads. [fadeChild]
/// false when the children fade themselves in (FirstLoadFadeIn).
List<Widget> handoffChildren({
  Key? key,
  required Widget skeleton,
  required List<Widget>? children,
  int head = 24,
  bool fadeChild = true,
}) => [
  TikumHandoff(
    key: key,
    skeleton: skeleton,
    fadeChild: fadeChild,
    child: children == null
        ? null
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children.take(head).toList(),
          ),
  ),
  ...?children?.skip(head),
];

/// [handoffChildren] of the list under a segmented control: when [tab]
/// changes, the first [head] slide with the pill ([TikumTabSwitcher]).
List<Widget> tabListChildren({
  required int tab,
  required Widget skeleton,
  required List<Widget>? children,
  int head = 24,
  bool fadeChild = true,
}) {
  final [first, ...rest] = handoffChildren(
    skeleton: skeleton,
    children: children,
    head: head,
    fadeChild: fadeChild,
  );
  return [TikumTabSwitcher(tab: tab, child: first), ...rest];
}
