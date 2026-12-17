import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Makes a small control answer taps on at least 48x48 px without changing
/// its look or its place: a tap just outside [child] counts as one on it.
///
/// Only where the parent reaches: a parent doesn't pass on taps outside its
/// own box, so a row or a scroll view around it needs the room.
class TikumTouchTarget extends SingleChildRenderObjectWidget {
  const TikumTouchTarget({super.key, this.reach, required Widget super.child});

  /// How far past [child] a tap counts. Null: evenly, up to 48 px.
  final EdgeInsets? reach;

  /// The smallest touch area (Android's 48 dp).
  static const double minSize = 48;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTouchTarget(reach);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderTouchTarget).reach = reach;
  }
}

class _RenderTouchTarget extends RenderProxyBox {
  _RenderTouchTarget(this.reach);

  EdgeInsets? reach;

  Rect get _area {
    final bounds = Offset.zero & size;
    if (reach case final reach?) return reach.inflateRect(bounds);
    return Rect.fromCenter(
      center: bounds.center,
      width: math.max(size.width, TikumTouchTarget.minSize),
      height: math.max(size.height, TikumTouchTarget.minSize),
    );
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (super.hitTest(result, position: position)) return true;
    if (size.isEmpty || !_area.contains(position)) return false;
    // Counts as a tap on the middle of the child.
    final center = size.center(Offset.zero);
    return result.addWithPaintOffset(
      offset: position - center,
      position: position,
      hitTest: (result, position) => child!.hitTest(result, position: position),
    );
  }
}
