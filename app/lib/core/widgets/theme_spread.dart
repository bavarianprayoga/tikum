import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../motion.dart';

/// Around the whole app ([builder] builds the MaterialApp): a change between
/// dark and light spreads in a circle from the last tap ([run]), over a
/// still picture of the old screen. Any other change of the theme, the
/// phone's own included, keeps the MaterialApp's fade, which `spreading`
/// turns off meanwhile.
class TikumThemeSpread extends StatefulWidget {
  const TikumThemeSpread({super.key, required this.builder});

  final Widget Function(BuildContext context, bool spreading) builder;

  /// Runs [change], which sets the theme, and spreads the new look out from
  /// where the user just tapped. Only runs it when the app already looks
  /// like [to], under reduced motion, or when there is no picture to take.
  static Future<void> run(
    BuildContext context, {
    required Brightness to,
    required Future<void> Function() change,
  }) {
    final spread = context.findAncestorStateOfType<_TikumThemeSpreadState>();
    if (spread == null ||
        TikumMotion.reduced(context) ||
        Theme.of(context).brightness == to) {
      return change();
    }
    return spread._run(MediaQuery.devicePixelRatioOf(context), change);
  }

  @override
  State<TikumThemeSpread> createState() => _TikumThemeSpreadState();
}

class _TikumThemeSpreadState extends State<TikumThemeSpread>
    with SingleTickerProviderStateMixin {
  final _app = GlobalKey(debugLabel: 'app');

  late final AnimationController _circle =
      AnimationController(vsync: this, duration: TikumMotion.signature)
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed) _clear();
        });

  /// The screen before the change; null when nothing spreads.
  ui.Image? _before;

  /// Where the last finger went down: the option that was tapped.
  Offset _tap = Offset.zero;
  Offset _from = Offset.zero;

  void _clear() {
    final before = _before;
    if (before == null) return;
    setState(() => _before = null);
    // Not while the last frame may still draw it.
    WidgetsBinding.instance.addPostFrameCallback((_) => before.dispose());
  }

  Future<void> _run(double ratio, Future<void> Function() change) async {
    final app = _app.currentContext?.findRenderObject();
    ui.Image? before;
    if (app is RenderRepaintBoundary) {
      try {
        before = app.toImageSync(pixelRatio: ratio);
      } on Object {
        // No picture: the theme fades instead.
      }
    }
    if (before == null) return change();
    _clear();
    _circle.value = 0;
    setState(() {
      _before = before;
      _from = _tap;
    });
    final saved = change();
    // The new look is drawn under the picture first.
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) unawaited(_circle.forward(from: 0));
    await saved;
  }

  @override
  void dispose() {
    _circle.dispose();
    _before?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final before = _before;
    return Listener(
      onPointerDown: (event) => _tap = event.position,
      child: Stack(
        alignment: Alignment.topLeft,
        fit: StackFit.expand,
        // Above the MaterialApp there is no Directionality yet.
        textDirection: TextDirection.ltr,
        children: [
          RepaintBoundary(
            key: _app,
            child: widget.builder(context, before != null),
          ),
          if (before != null)
            IgnorePointer(
              child: CustomPaint(
                painter: _OutsidePainter(before, _from, _circle),
              ),
            ),
        ],
      ),
    );
  }
}

/// [image] over everything outside the growing circle.
class _OutsidePainter extends CustomPainter {
  _OutsidePainter(this.image, this.center, this.progress)
    : super(repaint: progress);

  final ui.Image image;
  final Offset center;
  final Animation<double> progress;

  @override
  void paint(Canvas canvas, Size size) {
    final screen = Offset.zero & size;
    final reach = [
      screen.topLeft,
      screen.topRight,
      screen.bottomLeft,
      screen.bottomRight,
    ].map((corner) => (corner - center).distance).reduce(math.max);
    final radius = reach * TikumMotion.standard.transform(progress.value);
    canvas
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(screen)
          ..addOval(Rect.fromCircle(center: center, radius: radius)),
      )
      ..drawImageRect(
        image,
        Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
        screen,
        Paint()..filterQuality = FilterQuality.low,
      );
  }

  @override
  bool shouldRepaint(_OutsidePainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.center != center;
}
