import 'dart:ui' as ui show Picture;

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../motion.dart';
import '../theme.dart';

/// One value per SVG in app/assets/images/empty/: the illustrations of the
/// empty screens, drawn in the dark palette with the violet accent.
enum TikumIllustration {
  sessions(_sessions),
  chats(_chats),
  notifications(_notifications),
  friends(_friends),
  search(_search);

  const TikumIllustration(this.layers);

  /// Paint in SVG order even when the backmost object arrives last.
  final List<SceneLayer> layers;

  String get asset => 'assets/images/empty/$name.svg';
}

/// Consecutive groups that move as one. Positions are in the SVG's viewBox,
/// turns in radians and times in fractions of [TikumMotion.scene].
class SceneLayer {
  const SceneLayer(
    this.groups,
    this.start,
    this.end, {
    this.offset = Offset.zero,
    this.turn = 0,
    this.scaleX = 1,
    this.scaleY = 1,
    this.pivot = Offset.zero,
    this.slope = 0,
    this.curve = Curves.easeOutQuad,
    this.fade = true,
  });

  final List<String> groups;
  final double start, end;
  final Offset offset;
  final double turn, scaleX, scaleY;
  final Offset pivot;
  final double slope;
  final Curve curve;
  final bool fade;

  /// Fade in early so the landing is visible at full weight.
  ({Offset offset, double turn, Offset scale, double skew, double opacity}) at(
    double time,
  ) {
    final t = ((time - start) / (end - start)).clamp(0.0, 1.0);
    final left = 1 - curve.transform(t);
    final y = 1 + (scaleY - 1) * left;
    return (
      offset: offset * left,
      turn: turn * left,
      scale: Offset(1 + (scaleX - 1) * left, y),
      // Keep both feet or both pins fixed along their sloping hinge.
      skew: slope * (1 - y),
      opacity: fade ? (3 * t).clamp(0.0, 1.0) : 1.0,
    );
  }
}

const _sessions = [
  SceneLayer(['court', 'lines'], 0, 0.1, fade: false),
  SceneLayer(['net', 'posts', 'bands'], 0.08, 0.48, offset: Offset(0, -9)),
  // Roll 28 units down the court on a radius of 16.
  SceneLayer(
    ['ball'],
    0.44,
    1,
    offset: Offset(-24.25, -14),
    pivot: Offset(60.24, 99),
    turn: -1.75,
  ),
];

const _chats = [
  SceneLayer(['paving', 'shade'], 0, 0.1, fade: false),
  SceneLayer(
    ['stand', 'east', 'table', 'west'],
    0.06,
    0.36,
    offset: Offset(0, -12),
  ),
  SceneLayer(['coffee'], 0.32, 0.54, offset: Offset(0, -8)),
  SceneLayer(['tea'], 0.39, 0.61, offset: Offset(0, -8)),
  SceneLayer(
    ['parasol', 'cap'],
    0.6,
    1,
    pivot: Offset(89, 14),
    scaleX: 0.1,
    scaleY: 1.12,
    curve: Cubic(0.3, 0, 0.25, 1.14),
  ),
];

const _notifications = [
  SceneLayer(['base', 'paving'], 0, 0.1, fade: false),
  SceneLayer(
    ['feet', 'board', 'ledge'],
    0.06,
    0.43,
    pivot: Offset(94.89, 94),
    slope: 39.5 / 68.41,
    scaleY: 0.35,
  ),
  SceneLayer(
    ['notes'],
    0.6,
    0.94,
    pivot: Offset(110.84, 56.39),
    slope: 18.52 / 23.44,
    scaleY: 0.2,
  ),
  SceneLayer(['roof'], 0.38, 0.65, offset: Offset(0, -10)),
  SceneLayer(['pot'], 0.64, 0.85, offset: Offset(0, -8)),
  SceneLayer(
    ['leaves'],
    0.8,
    1,
    pivot: Offset(59.38, 93.5),
    scaleX: 0.55,
    scaleY: 0.2,
  ),
];

const _friends = [
  SceneLayer(['grass', 'lawn'], 0, 0.1, fade: false),
  SceneLayer(
    ['mat', 'tufts'],
    0.04,
    0.32,
    pivot: Offset(130.4, 91.5),
    scaleX: 0.72,
    scaleY: 0.72,
  ),
  SceneLayer(['frame', 'bench'], 0.23, 0.51, offset: Offset(0, -10)),
  SceneLayer(['shade', 'guitar'], 0.67, 1, pivot: Offset(86, 78), turn: -0.3),
  SceneLayer(['plates', 'cups'], 0.43, 0.66, offset: Offset(0, -7)),
  SceneLayer(['basket'], 0.5, 0.74, offset: Offset(0, -10)),
];

const _search = [
  SceneLayer(['tile', 'paths'], 0, 0.1, fade: false),
  SceneLayer(['east'], 0.63, 1, pivot: Offset(120, 30.5), turn: 0.38),
  SceneLayer(['post'], 0.05, 0.38, pivot: Offset(120, 100.5), scaleY: 0.15),
  SceneLayer(['west'], 0.34, 0.64, pivot: Offset(111.34, 46), turn: -0.35),
  SceneLayer(['south'], 0.48, 0.78, pivot: Offset(128.66, 69.5), turn: -0.3),
  SceneLayer(
    ['shrub'],
    0.53,
    0.88,
    pivot: Offset(195, 112),
    scaleX: 0.4,
    scaleY: 0.1,
  ),
];

/// Swaps the dark palette's colours an illustration is drawn in for the same
/// roles of [palette], so it follows the mode and the accent.
class IllustrationColors extends ColorMapper {
  const IllustrationColors(this.palette);

  final TikumPalette palette;

  /// The colours an illustration may use, with the role each one stands for.
  static final Map<Color, Color Function(TikumPalette)> roles = {
    TikumPalette.dark.ink: (p) => p.ink,
    TikumPalette.dark.inkMuted: (p) => p.inkMuted,
    TikumPalette.dark.inkSubtle: (p) => p.inkSubtle,
    TikumPalette.dark.surface: (p) => p.surface,
    TikumPalette.dark.surfaceMuted: (p) => p.surfaceMuted,
    TikumPalette.dark.border: (p) => p.border,
    TikumPalette.dark.borderStrong: (p) => p.borderStrong,
    TikumPalette.dark.accent: (p) => p.accent,
  };

  @override
  Color substitute(
    String? id,
    String elementName,
    String attributeName,
    Color color,
  ) => roles[color]?.call(palette) ?? color;

  // By value: flutter_svg caches a parsed picture by its mapper.
  @override
  bool operator ==(Object other) =>
      other is IllustrationColors && other.palette == palette;

  @override
  int get hashCode => palette.hashCode;
}

/// The meeting spot sets itself up once. Recolouring it leaves everything
/// where it is, even halfway through the entrance.
class TikumIllustrationView extends StatefulWidget {
  const TikumIllustrationView(this.illustration, {super.key});

  final TikumIllustration illustration;

  @override
  State<TikumIllustrationView> createState() => _TikumIllustrationViewState();
}

class _TikumIllustrationViewState extends State<TikumIllustrationView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion;
  List<ui.Picture> _pictures = const [];
  TikumPalette? _palette;
  int _loadId = 0;
  bool _reduced = false;

  @override
  void initState() {
    super.initState();
    _motion = AnimationController(vsync: this, duration: TikumMotion.scene);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = TikumMotion.reduced(context);
    if (_reduced && _motion.isAnimating) _motion.value = 1;
    final palette = context.colors;
    if (palette == _palette) return;
    _palette = palette;
    _load(palette);
  }

  @override
  void didUpdateWidget(TikumIllustrationView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.illustration == widget.illustration) return;
    _motion.reset();
    _dispose(_pictures);
    _pictures = const [];
    _load(_palette!);
  }

  // ponytail: the 200 ms theme animation can reparse the layers for each
  // intermediate palette. Pass the final palette if a change ever stutters.
  Future<void> _load(TikumPalette palette) async {
    final id = ++_loadId;
    final scene = widget.illustration;
    final svg = await DefaultAssetBundle.of(context).loadString(scene.asset);
    if (!mounted || id != _loadId) return;

    // Only the two-space groups are layers. Keep transforms and local defs
    // (the paving's clip path) intact inside each group.
    final header = svg.substring(0, svg.indexOf('>') + 1);
    final pattern = RegExp(
      r'^  <g id="([^"]+)".*?^  </g>',
      multiLine: true,
      dotAll: true,
    );
    final groups = {for (final m in pattern.allMatches(svg)) m[1]!: m[0]!};
    final colors = IllustrationColors(palette);
    Future<ui.Picture> load(SceneLayer layer) async {
      final body = layer.groups.map((name) => groups[name]!).join();
      final info = await vg.loadPicture(
        SvgStringLoader('$header$body</svg>', colorMapper: colors),
        null,
      );
      return info.picture;
    }

    final pictures = await Future.wait(
      scene.layers.map(load),
      cleanUp: (picture) => picture.dispose(),
    );
    if (!mounted || id != _loadId) {
      _dispose(pictures);
      return;
    }
    if (_pictures.isEmpty) {
      if (_reduced) {
        _motion.value = 1;
      } else {
        _motion.forward();
      }
    }
    _dispose(_pictures);
    setState(() => _pictures = pictures);
  }

  static void _dispose(List<ui.Picture> pictures) {
    for (final picture in pictures) {
      picture.dispose();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    _dispose(_pictures);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(
        size: const Size(200, 150),
        painter: _pictures.isEmpty
            ? null
            : _ScenePainter(widget.illustration.layers, _pictures, _motion),
      ),
    ),
  );
}

class _ScenePainter extends CustomPainter {
  _ScenePainter(this.layers, this.pictures, this.motion)
    : super(repaint: motion);

  final List<SceneLayer> layers;
  final List<ui.Picture> pictures;
  final Animation<double> motion;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / 240, size.height / 180);
    for (var i = 0; i < layers.length; i++) {
      final layer = layers[i];
      if (motion.value >= layer.end) {
        canvas.drawPicture(pictures[i]);
        continue;
      }
      final pose = layer.at(motion.value);
      if (pose.opacity == 0) continue;
      final pivot = layer.pivot;
      final origin = pivot + pose.offset;
      canvas
        ..save()
        ..translate(origin.dx, origin.dy)
        ..rotate(pose.turn)
        ..skew(0, pose.skew)
        ..scale(pose.scale.dx, pose.scale.dy)
        ..translate(-pivot.dx, -pivot.dy);
      if (pose.opacity < 1) {
        // Fade the whole object so overlapping faces stay opaque to each other.
        canvas.saveLayer(
          const Rect.fromLTWH(0, 0, 240, 180),
          Paint()..color = Color.fromRGBO(255, 255, 255, pose.opacity),
        );
      }
      canvas.drawPicture(pictures[i]);
      if (pose.opacity < 1) canvas.restore();
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ScenePainter oldDelegate) =>
      oldDelegate.pictures != pictures;
}
