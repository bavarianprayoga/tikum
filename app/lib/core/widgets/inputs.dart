import 'dart:math' as math;

import 'package:flutter/services.dart' show LengthLimitingTextInputFormatter;
import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../theme.dart';
import 'icon.dart';
import 'icon_switcher.dart';
import 'labels.dart' show TikumBadge;
import 'motion_widgets.dart';
import 'pressable.dart';
import 'touch_target.dart';

const double _disabledOpacity = 0.4;

/// Labelled text input (wraps a real TextField). Focused / Error / Placeholder /
/// Filled look come from focus, errorText and content. readOnly + onTap =
/// picker field (date, location) with a trailing chevron.
class TikumTextField extends StatefulWidget {
  const TikumTextField({
    super.key,
    this.label,
    this.hint,
    this.controller,
    this.errorText,
    this.helperText,
    this.multiline = false,
    this.leadingIcon,
    this.trailingIcon,
    this.trailing,
    this.tagLabel,
    this.readOnly = false,
    this.onTap,
    this.onChanged,
    this.keyboardType,
    this.obscureText = false,
    this.textInputAction,
    this.semanticLabel,
    this.highlightColor,
    this.fieldWrapper,
    this.maxLength,
  });

  /// Typing and pasting stop at this many characters: the API's limit on
  /// the field, so it never answers `400 VALIDATION_FAILED` for its length.
  final int? maxLength;

  /// Border colour while set (a picker whose value just moved); an error
  /// or focus wins over it.
  final Color? highlightColor;

  /// Wraps the inner input, e.g. to crossfade a picker's value.
  final Widget Function(Widget field)? fieldWrapper;

  final String? label;

  /// Screen-reader name of the field when its visible label is drawn
  /// outside it (e.g. TikumPasswordField); defaults to [label].
  final String? semanticLabel;
  final String? hint;
  final String? errorText;
  final String? helperText;
  final String? tagLabel;
  final TextEditingController? controller;
  final bool multiline;
  final bool readOnly;
  final bool obscureText;
  final TikumIcons? leadingIcon;
  final TikumIcons? trailingIcon;

  /// Controls at the end of the box, at most 40 px tall (a count field's
  /// − and +); in place of [trailingIcon].
  final Widget? trailing;
  final VoidCallback? onTap;
  final ValueChanged<String>? onChanged;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;

  @override
  State<TikumTextField> createState() => _TikumTextFieldState();
}

class _TikumTextFieldState extends State<TikumTextField> {
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChange);
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChange);
    _focus.dispose();
    super.dispose();
  }

  void _onFocusChange() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final hasError = widget.errorText != null;
    final message = hasError ? widget.errorText : widget.helperText;
    final focused = _focus.hasFocus;
    final multi = widget.multiline && !widget.obscureText;
    final trailing =
        widget.trailingIcon ??
        (widget.readOnly ? TikumIcons.chevronRight : null);

    final Color borderColor;
    final double borderWidth;
    if (hasError) {
      borderColor = TikumColors.alert;
      borderWidth = 1;
    } else if (focused) {
      borderColor = context.colors.ink;
      borderWidth = 1.5;
    } else if (widget.highlightColor != null) {
      borderColor = widget.highlightColor!;
      borderWidth = 1;
    } else {
      borderColor = context.colors.border;
      borderWidth = 1;
    }

    final hasLabel = widget.label != null || widget.tagLabel != null;
    final colors = context.colors;

    Widget icon(TikumIcons value) {
      return SizedBox(
        height: 20,
        child: Center(
          // The password eye melts from open to shut.
          child: TikumIconSwitcher(
            value: value,
            child: TikumIcon(value, size: 18, color: colors.inkMuted),
          ),
        ),
      );
    }

    final textStyle = TikumText.body14.copyWith(
      height: 20 / 14,
      color: colors.ink,
    );

    Widget field = TextField(
      controller: widget.controller,
      focusNode: _focus,
      readOnly: widget.readOnly,
      obscureText: widget.obscureText,
      onChanged: widget.onChanged,
      onTap: widget.readOnly ? null : widget.onTap,
      keyboardType:
          widget.keyboardType ?? (multi ? TextInputType.multiline : null),
      textInputAction: widget.textInputAction,
      inputFormatters: [
        if (widget.maxLength case final max?)
          LengthLimitingTextInputFormatter(max),
      ],
      minLines: multi ? 2 : null,
      maxLines: multi ? 6 : 1,
      style: textStyle,
      cursorColor: context.colors.accent,
      decoration: InputDecoration.collapsed(
        hintText: widget.hint,
        hintStyle: textStyle.copyWith(color: colors.inkMuted),
      ),
    );
    if (widget.readOnly) {
      field = IgnorePointer(child: field);
    }
    // The visible label is a separate Text: give the field its name so a
    // screen reader says "Email, edit box", not just "edit box".
    // (A tappable read-only field is labelled as a button below instead.)
    final name = widget.semanticLabel ?? widget.label;
    final isButton = widget.readOnly && widget.onTap != null;
    if (name != null && !isButton) {
      field = Semantics(label: name, child: field);
    }
    field = widget.fieldWrapper?.call(field) ?? field;

    Widget box = AnimatedContainer(
      duration: TikumMotion.of(context, TikumMotion.short),
      constraints: BoxConstraints(minHeight: multi ? 64 : 42),
      // The stroke sits inside the 42px (or 64px) Figma box, so padding
      // shrinks as the stroke grows.
      // Controls fill the height, with 1 px for the stroke.
      padding: widget.trailing == null
          ? EdgeInsets.symmetric(
              horizontal: 12 - borderWidth,
              vertical: 11 - borderWidth,
            )
          : EdgeInsets.fromLTRB(12 - borderWidth, 1, 1, 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor, width: borderWidth),
      ),
      child: Row(
        crossAxisAlignment: multi
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          if (widget.leadingIcon != null) ...[
            icon(widget.leadingIcon!),
            const SizedBox(width: 8),
          ],
          Expanded(child: field),
          if (widget.trailing case final controls?)
            controls
          else if (trailing != null) ...[
            const SizedBox(width: 8),
            icon(trailing),
          ],
        ],
      ),
    );

    box = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.readOnly ? widget.onTap : () => _focus.requestFocus(),
      child: box,
    );
    if (widget.readOnly && widget.onTap != null) {
      box = Semantics(button: true, label: widget.label, child: box);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasLabel) ...[
          Row(
            children: [
              if (widget.label != null)
                Flexible(
                  // Read with the field itself, not twice.
                  child: ExcludeSemantics(
                    child: Text(
                      widget.label!,
                      style: TikumText.body12Medium.copyWith(
                        color: colors.inkMuted,
                      ),
                    ),
                  ),
                ),
              if (widget.label != null && widget.tagLabel != null)
                const SizedBox(width: 6),
              if (widget.tagLabel != null) _InlineTag(widget.tagLabel!),
            ],
          ),
          const SizedBox(height: TikumSpace.xs),
        ],
        box,
        // The message line grows in under the field, and a helper turns
        // into an error in place (crossfade, no jump).
        TikumAnimatedSize(
          duration: TikumMotion.of(context, TikumMotion.short),
          curve: TikumMotion.enter,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: TikumMotion.fadeOf(context, TikumMotion.short),
            reverseDuration: TikumMotion.exitOf(context, TikumMotion.short),
            layoutBuilder: (current, previous) => Stack(
              alignment: AlignmentDirectional.topStart,
              children: [...previous, ?current],
            ),
            child: message == null
                ? const SizedBox(
                    key: ValueKey('no-message'),
                    width: double.infinity,
                  )
                : Padding(
                    key: ValueKey('${hasError ? 'error' : 'helper'}:$message'),
                    padding: const EdgeInsets.only(top: TikumSpace.xs),
                    // A new error is announced as soon as it appears.
                    child: Semantics(
                      liveRegion: hasError,
                      child: Text(
                        message,
                        style: TikumText.body11.copyWith(
                          color: hasError ? colors.alertText : colors.inkMuted,
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

/// Small Accent tag drawn next to a field label.
class _InlineTag extends StatelessWidget {
  const _InlineTag(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.colors.accent,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          label.toUpperCase(),
          style: TikumText.tag11.copyWith(color: context.colors.onAccent),
        ),
      ),
    );
  }
}

/// Pill search bar, 42 px tall, or taller when large text needs it. Shows
/// the clear icon while it has text; filter icon only when onFilterTap != null.
class TikumSearchField extends StatefulWidget {
  const TikumSearchField({
    super.key,
    this.hint = 'Search sessions',
    this.controller,
    this.onChanged,
    this.onSubmitted,
    this.onFilterTap,
    this.filterCount = 0,
    this.autofocus = false,
    this.maxLength,
  });

  final String hint;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onFilterTap;

  /// The filters that are on, counted on the filter icon.
  final int filterCount;
  final bool autofocus;

  /// Typing stops at this many characters (an API's limit on the query).
  final int? maxLength;

  @override
  State<TikumSearchField> createState() => _TikumSearchFieldState();
}

class _TikumSearchFieldState extends State<TikumSearchField> {
  TextEditingController? _ownController;

  TextEditingController get _controller =>
      widget.controller ?? (_ownController ??= TextEditingController());

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChange);
  }

  @override
  void didUpdateWidget(TikumSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      (oldWidget.controller ?? _ownController)?.removeListener(_onTextChange);
      _controller.addListener(_onTextChange);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onTextChange);
    _ownController?.dispose();
    super.dispose();
  }

  void _onTextChange() {
    setState(() {});
  }

  void _clear() {
    _controller.clear();
    widget.onChanged?.call('');
  }

  Widget _iconAction({
    required TikumIcons icon,
    required String label,
    int count = 0,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      label: label,
      value: count > 0 ? '$count on' : null,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        type: MaterialType.transparency,
        child: InkResponse(
          onTap: onTap,
          radius: 20,
          // 28px wide and the bar's height; the touch target around it
          // widens the hit area. The ripple is a circle round the icon.
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Center(
              child: count == 0
                  ? TikumIcon(icon, size: 20)
                  : Stack(
                      clipBehavior: Clip.none,
                      children: [
                        TikumIcon(icon, size: 20),
                        // Inside the bar: 11 px of it are above the icon.
                        Positioned(top: -9, left: 9, child: TikumBadge(count)),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasText = _controller.text.isNotEmpty;
    final textStyle = TikumText.body15.copyWith(
      height: 20 / 15,
      color: context.colors.ink,
    );

    return Container(
      height: math.max(42, MediaQuery.textScalerOf(context).scale(20) + 8),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: context.colors.surfaceMuted,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        children: [
          const SizedBox(width: 4),
          const TikumIcon(TikumIcons.search, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: _controller,
              autofocus: widget.autofocus,
              onChanged: widget.onChanged,
              onSubmitted: widget.onSubmitted,
              inputFormatters: [
                if (widget.maxLength case final max?)
                  LengthLimitingTextInputFormatter(max),
              ],
              textInputAction: TextInputAction.search,
              style: textStyle,
              cursorColor: context.colors.accent,
              decoration: InputDecoration.collapsed(
                hintText: widget.hint,
                hintStyle: textStyle.copyWith(color: context.colors.inkMuted),
              ),
            ),
          ),
          // The clear icon melts in with the first letter and out again.
          TikumTouchTarget(
            // To the left only beside the filter icon, so the two areas
            // don't overlap.
            reach: !hasText
                ? EdgeInsets.zero
                : widget.onFilterTap == null
                ? const EdgeInsets.only(left: 4, right: 10)
                : const EdgeInsets.only(left: 11, right: 3),
            child: TikumIconSwitcher(
              value: hasText,
              child: hasText
                  ? Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: _iconAction(
                        icon: TikumIcons.clear,
                        label: 'Clear search',
                        onTap: _clear,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
          if (widget.onFilterTap != null) ...[
            const SizedBox(width: 6),
            TikumTouchTarget(
              reach: const EdgeInsets.only(left: 3, right: 10),
              child: _iconAction(
                icon: TikumIcons.filter,
                label: 'Filter',
                count: widget.filterCount,
                onTap: widget.onFilterTap!,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 44x26 switch. The thumb widens under a finger (press) and follows a
/// sideways drag. Tapped or let go, it settles on its side with a spring
/// ([TikumMotion.snap]) that leaves at the finger's speed; a flick picks
/// the side it flicks towards. A new touch catches it mid-flight.
/// onChanged null = disabled (40% opacity). Semantics: toggled.
class TikumToggle extends StatefulWidget {
  const TikumToggle({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;

  @override
  State<TikumToggle> createState() => _TikumToggleState();
}

class _TikumToggleState extends State<TikumToggle>
    with SingleTickerProviderStateMixin {
  /// How much wider the thumb gets while pressed.
  static const double _stretch = 7;

  /// How far the thumb travels from off to on.
  static const double _travel = 18;

  /// A release at least this fast (px/s) picks the side it moves towards,
  /// wherever the thumb is.
  static const double _flick = 300;

  /// Where the thumb is: 0 off (left), 1 on (right).
  late final AnimationController _at = AnimationController(
    vsync: this,
    value: widget.value ? 1 : 0,
  );

  bool _dragging = false;

  /// The release speed of a drag that asked for the other value, kept
  /// until the value comes back.
  double? _pending;

  @override
  void didUpdateWidget(TikumToggle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onChanged == null && _dragging) {
      _dragging = false;
      _settle();
    } else if (widget.value != oldWidget.value && !_dragging) {
      _settle(_pending ?? _at.velocity);
    }
  }

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  /// To the side of the current value, leaving at [velocity] (travels per
  /// second).
  void _settle([double velocity = 0]) {
    _pending = null;
    TikumMotion.springTo(
      context,
      _at,
      widget.value ? 1 : 0,
      velocity: velocity,
      spring: TikumMotion.snap,
    );
  }

  /// A finger lands: it catches a thumb that is still settling. If it
  /// turns out to be a tap, the cancel lets the thumb go again.
  void _down(DragDownDetails _) => _at.stop();

  void _start(DragStartDetails _) {
    _at.stop();
    _pending = null;
    _dragging = true;
  }

  void _update(DragUpdateDetails details) {
    if (_dragging) _at.value += details.primaryDelta! / _travel;
  }

  void _end(DragEndDetails details) {
    if (!_dragging) return;
    _dragging = false;
    final speed = details.primaryVelocity ?? 0;
    final on = speed.abs() >= _flick ? speed > 0 : _at.value >= 0.5;
    final velocity = speed / _travel;
    final handler = widget.onChanged;
    if (on == widget.value || handler == null) {
      _settle(velocity);
      return;
    }
    // The new value comes back through didUpdateWidget, which settles
    // the thumb towards it. A parent that keeps the old value gets the
    // thumb back after the frame.
    _pending = velocity;
    handler(on);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final pending = _pending;
      if (mounted && pending != null) _settle(pending);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _cancel() {
    _dragging = false;
    _settle();
  }

  @override
  Widget build(BuildContext context) {
    final handler = widget.onChanged;
    final value = widget.value;
    final colors = context.colors;
    final fade = TikumMotion.fadeOf(context, TikumMotion.short);

    Widget track(bool pressed) => SizedBox(
      width: 44,
      height: 26,
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedContainer(
              duration: fade,
              decoration: BoxDecoration(
                color: value ? TikumColors.success : colors.border,
                borderRadius: BorderRadius.circular(13),
                border: Border.all(
                  color: value ? TikumColors.success : colors.borderStrong,
                  width: 2,
                ),
              ),
            ),
          ),
          TweenAnimationBuilder<double>(
            tween: Tween<double>(end: pressed ? 1 : 0),
            duration: TikumMotion.of(
              context,
              pressed ? TikumMotion.press : TikumMotion.medium,
            ),
            curve: TikumMotion.enter,
            child: AnimatedContainer(
              duration: fade,
              decoration: BoxDecoration(
                color: value ? TikumColors.onColor : colors.inkSubtle,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            builder: (context, press, thumb) => AnimatedBuilder(
              animation: _at,
              child: thumb,
              builder: (context, thumb) {
                final at = _at.value;
                // Pressed, it stretches towards the other side.
                return Positioned(
                  left: 3 + _travel * at - _stretch * press * at,
                  width: 20 + _stretch * press,
                  top: 3,
                  height: 20,
                  child: thumb!,
                );
              },
            ),
          ),
        ],
      ),
    );

    return Semantics(
      toggled: value,
      enabled: handler != null,
      label: widget.semanticLabel,
      onTap: handler == null ? null : () => handler(!value),
      excludeSemantics: true,
      child: Opacity(
        opacity: handler == null ? _disabledOpacity : 1,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: handler == null ? null : () => handler(!value),
          onHorizontalDragDown: handler == null ? null : _down,
          onHorizontalDragStart: handler == null ? null : _start,
          onHorizontalDragUpdate: handler == null ? null : _update,
          onHorizontalDragEnd: handler == null ? null : _end,
          onHorizontalDragCancel: handler == null ? null : _cancel,
          child: TikumPressBuilder(
            enabled: handler != null,
            builder: (context, pressed, _) => SizedBox(
              width: 48,
              height: 48,
              child: Center(child: track(pressed)),
            ),
          ),
        ),
      ),
    );
  }
}

enum TikumChipStyle { category, neutral }

enum TikumChipSize { medium, small }

/// categorySlug is required for TikumChipStyle.category (colour when selected).
class TikumChip extends StatelessWidget {
  const TikumChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.style = TikumChipStyle.neutral,
    this.size = TikumChipSize.medium,
    this.categorySlug,
    this.icon,
    this.trailingIcon,
    this.badge,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final TikumChipStyle style;
  final TikumChipSize size;
  final String? categorySlug;
  final TikumIcons? icon;

  /// After the label, e.g. [TikumIcons.caretDown] on a chip that opens a
  /// menu.
  final TikumIcons? trailingIcon;

  /// Count shown as a [TikumBadge] after the label when above 0.
  final int? badge;

  @override
  Widget build(BuildContext context) {
    final Color fill;
    final Color stroke;
    final Color labelColor;
    final TextStyle baseStyle;
    final colors = context.colors;
    if (!selected) {
      fill = colors.surface;
      stroke = colors.border;
      labelColor = colors.ink;
      baseStyle = TikumText.body13Medium;
    } else if (style == TikumChipStyle.category) {
      fill = TikumColors.category(categorySlug ?? 'others');
      stroke = fill;
      labelColor = TikumColors.onColor;
      baseStyle = TikumText.body13SemiBold;
    } else {
      fill = colors.ink;
      stroke = colors.ink;
      labelColor = colors.onInk;
      baseStyle = TikumText.body13Medium;
    }

    final small = size == TikumChipSize.small;
    final padding = small
        ? const EdgeInsets.symmetric(horizontal: 11, vertical: 5)
        : const EdgeInsets.symmetric(horizontal: 14, vertical: 7);

    final fade = TikumMotion.fadeOf(context, TikumMotion.short);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: stroke),
    );

    final chip = Semantics(
      button: true,
      selected: selected,
      enabled: onTap != null,
      // The fill and label colour fade (short) when the chip is ticked.
      child: AnimatedContainer(
        duration: fade,
        curve: TikumMotion.standard,
        clipBehavior: Clip.antiAlias,
        decoration: ShapeDecoration(color: fill, shape: shape),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            customBorder: shape,
            child: Padding(
              padding: padding,
              // Text line height 18 gives 32px (medium) and 28px (small) bars.
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    TikumIcon(icon!, size: 16, color: labelColor),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: AnimatedDefaultTextStyle(
                      duration: fade,
                      curve: TikumMotion.standard,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DefaultTextStyle.of(context).style.merge(
                        baseStyle.copyWith(color: labelColor, height: 18 / 13),
                      ),
                      child: Text(label),
                    ),
                  ),
                  if ((badge ?? 0) > 0) ...[
                    const SizedBox(width: 4),
                    TikumBadge(badge!),
                  ],
                  if (trailingIcon != null) ...[
                    const SizedBox(width: 4),
                    TikumIcon(trailingIcon!, size: 14, color: labelColor),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return TikumTouchTarget(child: chip);
  }
}

/// 2 or 3 equal segments, 38 px tall, or taller when large text needs it;
/// the selected one is Accent with a check icon. badges[i] (optional) shows a
/// count.
class TikumSegmentedControl extends StatelessWidget {
  const TikumSegmentedControl({
    super.key,
    required this.segments,
    required this.selectedIndex,
    required this.onChanged,
    this.badges,
  });

  final List<String> segments;
  final int selectedIndex;
  final ValueChanged<int> onChanged;
  final List<int?>? badges;

  @override
  Widget build(BuildContext context) {
    final n = segments.length;
    final fade = TikumMotion.of(context, TikumMotion.short);
    final children = <Widget>[];
    for (var i = 0; i < n; i++) {
      if (i > 0) {
        // Hidden next to the selected segment so it never draws over the pill.
        final besidePill = i == selectedIndex || i - 1 == selectedIndex;
        children.add(
          SizedBox(
            width: 1,
            child: AnimatedOpacity(
              opacity: besidePill ? 0 : 1,
              duration: fade,
              child: ColoredBox(color: context.colors.borderStrong),
            ),
          ),
        );
      }
      final badge = (badges != null && i < badges!.length) ? badges![i] : null;
      children.add(
        Expanded(
          child: _Segment(
            label: segments[i],
            active: i == selectedIndex,
            badge: badge,
            onTap: () => onChanged(i),
          ),
        ),
      );
    }

    return Container(
      height: math.max(38, MediaQuery.textScalerOf(context).scale(16) + 14),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.colors.borderStrong),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // The accent pill slides under the segments to the selected one.
          AnimatedAlign(
            alignment: Alignment(
              n > 1 ? -1 + 2 * selectedIndex / (n - 1) : 0,
              0,
            ),
            duration: TikumMotion.of(context, TikumMotion.medium),
            curve: TikumMotion.standard,
            child: FractionallySizedBox(
              widthFactor: n > 0 ? 1 / n : 1,
              heightFactor: 1,
              child: ColoredBox(color: context.colors.accent),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ],
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    required this.label,
    required this.active,
    required this.badge,
    required this.onTap,
  });

  final String label;
  final bool active;
  final int? badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = active ? context.colors.onAccent : context.colors.ink;
    final style = DefaultTextStyle.of(context).style.merge(
      (active ? TikumText.body13SemiBold : TikumText.body13Medium).copyWith(
        color: color,
        height: 16 / 13,
      ),
    );
    final short = TikumMotion.of(context, TikumMotion.short);

    return Semantics(
      button: true,
      selected: active,
      // Transparent so the sliding pill shows through; the ripple stays.
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // The check grows in on the selected segment and folds away
                // on the others.
                TikumAnimatedSize(
                  duration: short,
                  curve: TikumMotion.enter,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    widthFactor: active ? 1 : 0,
                    heightFactor: 1,
                    child: AnimatedOpacity(
                      opacity: active ? 1 : 0,
                      duration: short,
                      child: Padding(
                        padding: EdgeInsets.only(right: 6),
                        child: TikumIcon(
                          TikumIcons.check,
                          size: 16,
                          color: context.colors.onAccent,
                        ),
                      ),
                    ),
                  ),
                ),
                Flexible(
                  // Large text shrinks to stay whole.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: AnimatedDefaultTextStyle(
                      style: style,
                      duration: short,
                      maxLines: 1,
                      softWrap: false,
                      child: Text(label),
                    ),
                  ),
                ),
                if (badge != null) ...[
                  const SizedBox(width: 6),
                  _CountPill(count: badge!, onAccent: active),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Count pill drawn inline so inputs.dart does not depend on labels.dart.
/// On the active (Accent) segment it inverts: onAccent fill, accent text.
/// One digit is a circle, more grow it into a pill. The number rolls when
/// it changes ([TikumCountTicker]).
class _CountPill extends StatelessWidget {
  const _CountPill({required this.count, required this.onAccent});

  final int count;
  final bool onAccent;

  @override
  Widget build(BuildContext context) {
    final short = TikumMotion.of(context, TikumMotion.short);
    return AnimatedContainer(
      duration: short,
      constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: onAccent ? context.colors.onAccent : context.colors.accent,
        borderRadius: BorderRadius.circular(9),
      ),
      // Not the container's own alignment: that fills the segment's height
      // and stretches the circle into an oval.
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: AnimatedDefaultTextStyle(
          duration: short,
          style: DefaultTextStyle.of(context).style.merge(
            TikumText.body11Bold.copyWith(
              color: onAccent ? context.colors.accent : context.colors.onAccent,
            ),
          ),
          child: TikumCountTicker('$count'),
        ),
      ),
    );
  }
}
