import 'package:google_maps_flutter/google_maps_flutter.dart'
    show CameraPosition, GoogleMap, LatLng;

import 'dart:math' as math;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../models/place.dart' show GeoPoint;
import '../motion.dart';
import '../theme.dart';
import 'buttons.dart';
import 'feedback.dart' show TikumSheetHandle;
import 'icon.dart';
import 'inputs.dart';
import 'labels.dart';
import 'metadata.dart';
import 'touch_target.dart';

// ---------------------------------------------------------------------------
// Form rows
// ---------------------------------------------------------------------------

/// Label (+ optional description) with a TikumToggle on the right. Tapping
/// anywhere on the row flips the value.
class TikumToggleRow extends StatelessWidget {
  const TikumToggleRow({
    super.key,
    required this.label,
    this.description,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String? description;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final handler = onChanged;
    final VoidCallback? toggle = handler == null ? null : () => handler(!value);

    return Semantics(
      toggled: value,
      enabled: handler != null,
      label: label,
      hint: description,
      onTap: toggle,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: toggle,
          borderRadius: BorderRadius.circular(8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: TikumSpace.xs,
                  children: [
                    Text(label, style: TikumText.body14Medium),
                    if (description != null)
                      Text(
                        description!,
                        style: TikumText.body11.copyWith(
                          color: context.colors.inkMuted,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              TikumToggle(value: value, onChanged: onChanged),
            ],
          ),
        ),
      ),
    );
  }
}

/// Place search result: 36px Surface muted circle with an 18px icon (default
/// pin) + title and optional subtitle. 61px tall with a subtitle.
class TikumPlaceRow extends StatelessWidget {
  const TikumPlaceRow({
    super.key,
    required this.title,
    this.subtitle,
    this.icon = TikumIcons.pin,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final TikumIcons icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 61),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: context.colors.surfaceMuted,
                      shape: BoxShape.circle,
                    ),
                    child: TikumIcon(icon, size: 18),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: TikumSpace.xs,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TikumText.body15Medium,
                        ),
                        if (subtitle != null)
                          Text(
                            subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TikumText.body13.copyWith(
                              color: context.colors.inkMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Area option ("Cipulir" / "Kebayoran Lama · South Jakarta") with a 20px
/// check when selected. Separate rows with TikumDivider.
class TikumAreaRow extends StatelessWidget {
  const TikumAreaRow({
    super.key,
    required this.name,
    this.detail,
    required this.selected,
    this.onTap,
  });

  final String name;
  final String? detail;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      enabled: onTap != null,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 61),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TikumText.body15Medium,
                        ),
                        if (detail != null)
                          Text(
                            detail!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TikumText.body13.copyWith(
                              color: context.colors.inkMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (selected) ...[
                    const SizedBox(width: 12),
                    const TikumIcon(TikumIcons.check, size: 20),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Draft in the Create entry sheet: 40px swatch (category colour, Surface
/// muted when null), title + meta, trash icon (48px hit area).
class TikumDraftRow extends StatelessWidget {
  const TikumDraftRow({
    super.key,
    required this.title,
    this.meta,
    this.swatchColor,
    this.onTap,
    this.onDelete,
  });

  final String title;
  final List<String>? meta;
  final Color? swatchColor;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          // 8px vertical padding + the 48px trash hit area = 64px row.
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    button: true,
                    enabled: onTap != null,
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: swatchColor ?? context.colors.surfaceMuted,
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TikumText.body15Medium,
                              ),
                              if (meta != null)
                                TikumMetaLines(
                                  meta!,
                                  extraIcon: TikumIcons.pencil,
                                  style: TikumText.body13.copyWith(
                                    color: context.colors.inkMuted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (onDelete != null) ...[
                  const SizedBox(width: 12),
                  Semantics(
                    button: true,
                    label: 'Delete draft',
                    excludeSemantics: true,
                    onTap: onDelete,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onDelete,
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: TikumIcon(
                            TikumIcons.trash,
                            size: 20,
                            color: context.colors.alertText,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Map
// ---------------------------------------------------------------------------

const _mapAsset = 'assets/images/map.svg';

/// The map illustration is dark in both modes, so the text and the pin
/// drawn on it keep the dark palette.
const _onMap = TikumPalette.dark;

/// "Google" attribution, PJS Bold 12 Ink muted.
class _GoogleLabel extends StatelessWidget {
  const _GoogleLabel();

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Text(
        'Google',
        style: TikumText.body12SemiBold.copyWith(
          fontWeight: FontWeight.w700,
          color: _onMap.inkMuted,
        ),
      ),
    );
  }
}

/// Static dark map illustration that fills its parent (BoxFit.cover) with
/// street / area labels at fixed fractional positions and an optional
/// "Google" attribution at the bottom-left.
class TikumMapView extends StatelessWidget {
  const TikumMapView({
    super.key,
    this.showLabels = true,
    this.showAttribution = true,
    this.attributionPadding = const EdgeInsets.only(left: 12, bottom: 8),
  });

  final bool showLabels;
  final bool showAttribution;

  /// Only left and bottom are used.
  final EdgeInsets attributionPadding;

  /// (text, x fraction, y fraction, area label). Positions follow the roads
  /// drawn in map.svg.
  static const _labels = <(String, double, double, bool)>[
    ('Jl. Raya Kebayoran Lama', 0.54, 0.10, false),
    ('Jl. Ciledug Raya', 0.05, 0.315, false),
    ('Pasar Kebayoran Lama', 0.55, 0.385, false),
    ('CIPULIR', 0.38, 0.52, true),
    ('GROGOL SELATAN', 0.08, 0.70, true),
  ];

  static final _labelColor = _onMap.inkMuted.withValues(alpha: 0.8);
  static final _streetStyle = TikumText.body12Medium.copyWith(
    fontSize: 10,
    color: _labelColor,
  );
  static final _areaStyle = TikumText.body11Bold.copyWith(color: _labelColor);

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Map',
      image: true,
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final height = constraints.maxHeight;
          return ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                SvgPicture.asset(_mapAsset, fit: BoxFit.cover),
                if (showLabels && width.isFinite && height.isFinite)
                  for (final (text, fx, fy, area) in _labels)
                    Positioned(
                      left: width * fx,
                      top: height * fy,
                      child: Text(
                        text,
                        maxLines: 1,
                        softWrap: false,
                        style: area ? _areaStyle : _streetStyle,
                      ),
                    ),
                if (showAttribution)
                  Positioned(
                    left: attributionPadding.left,
                    bottom: attributionPadding.bottom,
                    child: const _GoogleLabel(),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Accent teardrop pin (32x43, 2px Ink stroke, 12px Ink dot) with a 14x5
/// black 50% shadow under the tip. Total 36x48. The tip touches the map at
/// [tipOffset] from the widget's top-left. While [lifted] (the map under it
/// moves) the pin rises [liftHeight] and its shadow shrinks to
/// [liftedShadowScale] (short, standard); it settles back (medium, enter).
class TikumMapPin extends StatelessWidget {
  const TikumMapPin({super.key, this.lifted = false});

  final bool lifted;

  static const double width = 36;
  static const double height = 48;

  /// Point of the pin (centre of the shadow) in widget coordinates.
  static const Offset tipOffset = Offset(18, 45.5);

  /// How far the pin rises while lifted.
  static const double liftHeight = 8;

  /// The shadow's scale while lifted.
  static const double liftedShadowScale = 0.6;

  @override
  Widget build(BuildContext context) {
    final duration = TikumMotion.of(
      context,
      lifted ? TikumMotion.short : TikumMotion.medium,
    );
    final curve = lifted ? TikumMotion.standard : TikumMotion.enter;
    return ExcludeSemantics(
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedScale(
              scale: lifted ? liftedShadowScale : 1,
              duration: duration,
              curve: curve,
              // About the shadow's centre, [tipOffset].
              alignment: const Alignment(0, 2 * 45.5 / height - 1),
              child: const CustomPaint(painter: _MapPinShadowPainter()),
            ),
            AnimatedSlide(
              offset: Offset(0, lifted ? -liftHeight / height : 0),
              duration: duration,
              curve: curve,
              child: const CustomPaint(painter: _MapPinPainter()),
            ),
          ],
        ),
      ),
    );
  }
}

/// The pin's 14x5 shadow under the tip.
class _MapPinShadowPainter extends CustomPainter {
  const _MapPinShadowPainter();

  // Black 50% (not a theme token; matches the Figma shadow).
  static const _shadow = Color(0x80000000);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(
      size.width / TikumMapPin.width,
      size.height / TikumMapPin.height,
    );
    canvas.drawOval(
      Rect.fromCenter(center: TikumMapPin.tipOffset, width: 14, height: 5),
      Paint()..color = _shadow,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MapPinShadowPainter oldDelegate) => false;
}

class _MapPinPainter extends CustomPainter {
  const _MapPinPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(
      size.width / TikumMapPin.width,
      size.height / TikumMapPin.height,
    );

    // Head circle r=15 at (18,17) and tip at (18,43); with the 2px stroke the
    // outer box is 32x43 (x 2..34, y 1..44).
    const head = Offset(18, 17);
    final path = Path()
      ..moveTo(18, 43)
      ..cubicTo(14, 36, 3, 26, 3, 17)
      ..arcTo(
        Rect.fromCircle(center: head, radius: 15),
        math.pi,
        math.pi,
        false,
      )
      ..cubicTo(33, 26, 22, 36, 18, 43)
      ..close();

    canvas.drawPath(path, Paint()..color = TikumColors.violet);
    canvas.drawPath(
      path,
      Paint()
        ..color = _onMap.ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(head, 6, Paint()..color = _onMap.ink);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MapPinPainter oldDelegate) => false;
}

/// Places a TikumMapPin so its tip sits on the centre of the parent.
class _CenteredPin extends StatelessWidget {
  const _CenteredPin();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Transform.translate(
        offset: Offset(0, TikumMapPin.height / 2 - TikumMapPin.tipOffset.dy),
        child: const TikumMapPin(),
      ),
    );
  }
}

/// Back button + search pill for the map. With [onTap] set the field is
/// read-only and the whole pill calls onTap (map screen); without it the
/// field is editable and shows the focused look (Surface muted + 1px Ink
/// stroke) while focused and a clear icon while it has text.
class TikumMapSearchBar extends StatefulWidget {
  const TikumMapSearchBar({
    super.key,
    required this.onBack,
    this.controller,
    this.hint = 'Search for a place',
    this.onChanged,
    this.onSubmitted,
    this.onTap,
    this.autofocus = false,
  });

  final VoidCallback? onBack;
  final TextEditingController? controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onTap;
  final bool autofocus;

  /// The bar's height (the Back button's; the 42px pill is centred in it),
  /// and where the pill starts.
  static const double height = 48;
  static const double pillLeft = 48 + 7;

  @override
  State<TikumMapSearchBar> createState() => _TikumMapSearchBarState();
}

class _TikumMapSearchBarState extends State<TikumMapSearchBar> {
  final FocusNode _focus = FocusNode();
  TextEditingController? _ownController;

  TextEditingController get _controller =>
      widget.controller ?? (_ownController ??= TextEditingController());

  @override
  void initState() {
    super.initState();
    _controller.addListener(_rebuild);
    _focus.addListener(_rebuild);
  }

  @override
  void didUpdateWidget(TikumMapSearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      (oldWidget.controller ?? _ownController)?.removeListener(_rebuild);
      _controller.addListener(_rebuild);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_rebuild);
    _focus.removeListener(_rebuild);
    _focus.dispose();
    _ownController?.dispose();
    super.dispose();
  }

  void _rebuild() {
    setState(() {});
  }

  void _clear() {
    _controller.clear();
    widget.onChanged?.call('');
  }

  @override
  Widget build(BuildContext context) {
    final readOnly = widget.onTap != null;
    final focused = !readOnly && _focus.hasFocus;
    final showClear = !readOnly && _controller.text.isNotEmpty;
    final textStyle = TikumText.body15.copyWith(
      height: 20 / 15,
      color: context.colors.ink,
    );

    Widget field = TextField(
      controller: _controller,
      focusNode: _focus,
      readOnly: readOnly,
      autofocus: widget.autofocus && !readOnly,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      textInputAction: TextInputAction.search,
      style: textStyle,
      cursorColor: context.colors.accent,
      decoration: InputDecoration.collapsed(
        hintText: widget.hint,
        hintStyle: textStyle.copyWith(color: context.colors.inkMuted),
      ),
    );
    if (readOnly) {
      field = IgnorePointer(child: field);
    }

    // The 1px stroke is always present (transparent when not focused) so the
    // content does not shift; padding 14 minus the stroke.
    Widget pill = AnimatedContainer(
      duration: TikumMotion.of(context, TikumMotion.short),
      height: 42,
      padding: EdgeInsets.only(left: 13, right: showClear ? 4 : 13),
      decoration: BoxDecoration(
        color: focused ? context.colors.surfaceMuted : context.colors.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: focused ? context.colors.ink : const Color(0x00000000),
        ),
      ),
      child: Row(
        children: [
          const TikumIcon(TikumIcons.search, size: 20),
          const SizedBox(width: 10),
          Expanded(child: field),
          if (showClear)
            // The pill is only 42 px tall and ends 4 px past the icon, so the
            // touch area can only widen, 6 px into the field (as on
            // TikumSearchField).
            TikumTouchTarget(
              reach: const EdgeInsets.only(left: 6),
              child: Semantics(
                button: true,
                label: 'Clear search',
                excludeSemantics: true,
                onTap: _clear,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _clear,
                  child: const SizedBox(
                    width: 36,
                    height: 40,
                    child: Center(child: TikumIcon(TikumIcons.clear, size: 18)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    if (readOnly) {
      pill = Semantics(
        button: true,
        label: widget.hint,
        excludeSemantics: true,
        onTap: widget.onTap,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: pill,
        ),
      );
    } else {
      pill = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _focus.requestFocus,
        child: pill,
      );
    }

    return Row(
      children: [
        TikumIconButton(
          icon: TikumIcons.arrowLeft,
          semanticLabel: 'Back',
          onPressed: widget.onBack,
        ),
        // 10px visual gap; the icon button already has 3px of hit area.
        const SizedBox(width: 7),
        Expanded(child: pill),
      ],
    );
  }
}

/// Content of the venue bottom sheet: grabber, place name + address,
/// divider, area with "Change", and "Use this location". While [lookingUp]
/// the venue text dims to 40% and both actions are off; a new venue
/// crossfades in (short).
class TikumVenueSheetBody extends StatelessWidget {
  const TikumVenueSheetBody({
    super.key,
    required this.placeName,
    this.address,
    required this.areaName,
    this.areaDetail,
    this.lookingUp = false,
    this.onChangeArea,
    this.onUse,
  });

  final String placeName;
  final String? address;
  final String areaName;
  final String? areaDetail;

  /// The spot under the pin is being looked up: [placeName] and [address]
  /// are about to change.
  final bool lookingUp;
  final VoidCallback? onChangeArea;
  final VoidCallback? onUse;

  @override
  Widget build(BuildContext context) {
    final muted13 = TikumText.body13.copyWith(color: context.colors.inkMuted);
    final fade = TikumMotion.fadeOf(context, TikumMotion.short);
    final onChangeArea = lookingUp ? null : this.onChangeArea;
    final onUse = lookingUp ? null : this.onUse;

    return Material(
      color: context.colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: TikumInsets.page.copyWith(
          bottom: TikumInsets.bottomGutter(context),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: TikumSpace.lg,
          children: [
            const TikumSheetHandle(),
            AnimatedOpacity(
              opacity: lookingUp ? 0.4 : 1,
              duration: fade,
              child: AnimatedSwitcher(
                duration: fade,
                reverseDuration: TikumMotion.exitOf(context, TikumMotion.short),
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.topLeft,
                  children: [...previous, ?current],
                ),
                child: Column(
                  key: ValueKey((placeName, address)),
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: TikumSpace.xs,
                  children: [
                    Text(placeName, style: TikumText.title18Bold),
                    if (address != null) Text(address!, style: muted13),
                  ],
                ),
              ),
            ),
            const TikumDivider(),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Area',
                  style: TikumText.body12Medium.copyWith(
                    color: context.colors.inkMuted,
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(areaName, style: TikumText.body15Medium),
                          if (areaDetail != null)
                            Text(areaDetail!, style: muted13),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Semantics(
                      button: true,
                      label: 'Change area',
                      excludeSemantics: true,
                      enabled: onChangeArea != null,
                      onTap: onChangeArea,
                      child: InkWell(
                        onTap: onChangeArea,
                        borderRadius: BorderRadius.circular(8),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: 48,
                            minWidth: 48,
                          ),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 4),
                            child: Center(
                              widthFactor: 1,
                              child: Text(
                                'Change',
                                style: TikumText.body14Medium,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            TikumButton(label: 'Use this location', onPressed: onUse),
          ],
        ),
      ),
    );
  }
}

/// Map preview of [height] (150px by default, radius 12) with the pin on
/// the centre, the "Google" label and, with [showMovePin], a "Move pin"
/// pill.
class TikumMapPreview extends StatelessWidget {
  const TikumMapPreview({
    super.key,
    this.onMovePin,
    this.center,
    this.height = 150,
    this.showMovePin = true,
  });

  final VoidCallback? onMovePin;
  final double height;

  /// False for a preview that only shows a point (a shared location).
  final bool showMovePin;

  /// The pin. With a Maps key the preview is a still Google map there;
  /// otherwise the static illustration.
  final GeoPoint? center;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (center case final c? when Env.hasMaps)
              IgnorePointer(
                child: GoogleMap(
                  initialCameraPosition: CameraPosition(
                    target: LatLng(c.lat, c.lng),
                    zoom: 16,
                  ),
                  liteModeEnabled: true,
                  zoomControlsEnabled: false,
                  myLocationButtonEnabled: false,
                  mapToolbarEnabled: false,
                ),
              )
            else
              const TikumMapView(showLabels: false),
            const _CenteredPin(),
            if (showMovePin)
              Positioned(
                right: 10,
                bottom: 10,
                child: Semantics(
                  button: true,
                  enabled: onMovePin != null,
                  child: Material(
                    color: context.colors.surface,
                    borderRadius: BorderRadius.circular(16),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: onMovePin,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 7,
                        ),
                        child: Text('Move pin', style: TikumText.body13Medium),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Attendance toggle, bullet box
// ---------------------------------------------------------------------------

/// "Came | No-show" pill. Came selected = Ink fill; No-show selected = Alert
/// fill. Each segment has a 48px tall hit area.
class TikumAttendanceToggle extends StatelessWidget {
  const TikumAttendanceToggle({
    super.key,
    required this.cameSelected,
    required this.onChanged,
  });

  /// true = Came, false = No-show.
  final bool cameSelected;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final handler = onChanged;
    return SizedBox(
      height: 48,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: 6.5,
            bottom: 6.5,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: context.colors.surfaceMuted,
                borderRadius: const BorderRadius.all(Radius.circular(10)),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _AttendanceSegment(
                  label: 'Came',
                  selected: cameSelected,
                  selectedFill: context.colors.ink,
                  selectedText: context.colors.onInk,
                  onTap: handler == null ? null : () => handler(true),
                ),
                _AttendanceSegment(
                  label: 'No-show',
                  selected: !cameSelected,
                  selectedFill: TikumColors.alert,
                  selectedText: TikumColors.onColor,
                  onTap: handler == null ? null : () => handler(false),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AttendanceSegment extends StatelessWidget {
  const _AttendanceSegment({
    required this.label,
    required this.selected,
    required this.selectedFill,
    required this.selectedText,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color selectedFill;
  final Color selectedText;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      enabled: onTap != null,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: 48,
          child: Center(
            child: AnimatedContainer(
              duration: TikumMotion.fadeOf(context, TikumMotion.short),
              // Two 70px segments + 3px padding each side = 146px.
              constraints: const BoxConstraints(minWidth: 70),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: selected ? selectedFill : context.colors.surfaceMuted,
                borderRadius: BorderRadius.circular(8),
              ),
              // Factors of 1 keep the box hugging the text (35px bar) while
              // centring it inside the 70px minimum width.
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TikumText.body12Medium.copyWith(
                    height: 15 / 12,
                    color: selected ? selectedText : context.colors.ink,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Surface muted summary box with "•" bullet lines (used in dialogs).
class TikumBulletBox extends StatelessWidget {
  const TikumBulletBox({super.key, required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final bulletStyle = TikumText.body14SemiBold.copyWith(
      fontWeight: FontWeight.w700,
      color: context.colors.inkMuted,
      height: 18 / 14,
    );
    final textStyle = TikumText.body13.copyWith(height: 18 / 13);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.colors.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: TikumSpace.sm,
        children: [
          for (final line in lines)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(child: Text('•', style: bulletStyle)),
                const SizedBox(width: 8),
                Expanded(child: Text(line, style: textStyle)),
              ],
            ),
        ],
      ),
    );
  }
}
