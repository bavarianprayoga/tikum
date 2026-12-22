import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../theme.dart';
import 'icon.dart';

/// One row of a menu ([showTikumMenu]).
class TikumMenuItem<T> {
  const TikumMenuItem({
    required this.value,
    required this.label,
    this.icon,
    this.alert = false,
    this.selected,
  });

  /// What the menu answers when the row is tapped.
  final T value;
  final String label;
  final TikumIcons? icon;

  /// In the palette's alertText (Report, Cancel session).
  final bool alert;

  /// Non-null in a choice: a check marks the current one.
  final bool? selected;
}

/// A menu item whose [value] runs as the menu closes.
typedef TikumMenuAction = TikumMenuItem<VoidCallback>;

/// Opens a menu that grows out of the widget of [anchor] (medium, enter) and
/// folds back into it (short, exit). Completes with the tapped row's value,
/// or null after Back or a tap outside. [label] names it for a screen
/// reader. Under reduced motion it fades in place.
///
/// For a few short choices next to what was tapped. Long lists and forms
/// stay in sheets.
Future<T?> showTikumMenu<T>(
  BuildContext anchor, {
  required String label,
  required List<TikumMenuItem<T>> items,
}) {
  final navigator = Navigator.of(anchor, rootNavigator: true);
  final box = anchor.findRenderObject()! as RenderBox;
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final rect = Rect.fromPoints(
    box.localToGlobal(Offset.zero, ancestor: overlay),
    box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
  );
  return navigator.push(
    _MenuRoute<T>(
      rect: rect,
      items: items,
      label: label,
      reduced: TikumMotion.reduced(anchor),
      transitionDuration: TikumMotion.fadeOf(anchor, TikumMotion.medium),
      reverseTransitionDuration: TikumMotion.fadeOf(anchor, TikumMotion.short),
    ),
  );
}

class _MenuRoute<T> extends PopupRoute<T> {
  _MenuRoute({
    required this.rect,
    required this.items,
    required this.label,
    required this.reduced,
    required this.transitionDuration,
    required this.reverseTransitionDuration,
  });

  /// What was tapped, in the overlay's coordinates.
  final Rect rect;
  final List<TikumMenuItem<T>> items;
  final String label;
  final bool reduced;

  @override
  final Duration transitionDuration;

  @override
  final Duration reverseTransitionDuration;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  String get barrierLabel => 'Close menu';

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final placement = _Placement(rect, MediaQuery.paddingOf(context));
    return CustomSingleChildLayout(
      delegate: placement,
      child: FadeTransition(
        // Readable early on the way in, gone with the fold on the way out.
        opacity: animation.drive(CurveTween(curve: const Interval(0, 0.6))),
        child: AnimatedBuilder(
          animation: animation,
          builder: (context, child) {
            final t = animation.status == AnimationStatus.reverse
                ? TikumMotion.exit.flipped.transform(animation.value)
                : TikumMotion.enter.transform(animation.value);
            return Transform.scale(
              scale: reduced ? 1 : 0.6 + 0.4 * t,
              alignment: placement.origin,
              child: child,
            );
          },
          child: Semantics(
            scopesRoute: true,
            namesRoute: true,
            explicitChildNodes: true,
            label: label,
            child: TikumMenuPanel(
              children: [
                for (final item in items)
                  TikumMenuRow(
                    label: item.label,
                    icon: item.icon,
                    alert: item.alert,
                    selected: item.selected,
                    maxLines: 2,
                    onTap: () => Navigator.of(context).pop(item.value),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Under the tapped widget, or above it when there's no room, with its edges
/// on the side of the screen the widget is on.
class _Placement extends SingleChildLayoutDelegate {
  _Placement(this.rect, this.padding);

  final Rect rect;
  final EdgeInsets padding;

  static const double _gap = 4;
  static const double _margin = 10;

  /// The point of the menu's edge next to the widget: it grows from there.
  /// Known once the menu was laid out.
  Alignment origin = Alignment.topRight;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(
        Size(
          math.max(0, constraints.maxWidth - 2 * _margin),
          math.max(0, constraints.maxHeight - padding.vertical - 2 * _margin),
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final onRight = rect.center.dx > size.width / 2;
    final x = (onRight ? rect.right - childSize.width : rect.left)
        .clamp(
          _margin,
          math.max(_margin, size.width - _margin - childSize.width),
        )
        .toDouble();
    final bottom = size.height - padding.bottom - _margin;
    final below = rect.bottom + _gap;
    final fits = below + childSize.height <= bottom;
    final y = fits
        ? below
        : math.max(
            padding.top + _margin,
            math.min(rect.top - _gap, bottom) - childSize.height,
          );
    origin = Alignment(
      childSize.width == 0
          ? 0.0
          : (2 * (rect.center.dx - x) / childSize.width - 1).clamp(-1.0, 1.0),
      fits ? -1 : 1,
    );
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_Placement oldDelegate) =>
      oldDelegate.rect != rect || oldDelegate.padding != padding;
}

/// The surface of a menu: 220 wide (more when a label needs it), radius 12,
/// with a shadow. It scrolls when it's taller than its room.
class TikumMenuPanel extends StatelessWidget {
  const TikumMenuPanel({super.key, required this.children, this.width});

  final List<Widget> children;

  /// Null: [minWidth], or as wide as the longest label.
  final double? width;

  static const double minWidth = 220;
  static const double maxWidth = 300;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(12));
    final rows = Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF000000).withValues(alpha: 0.38),
            blurRadius: 32,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Material(
        color: context.colors.surface,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: width != null
            ? SizedBox(width: width, child: rows)
            : ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: minWidth,
                  maxWidth: maxWidth,
                ),
                child: IntrinsicWidth(
                  child: SingleChildScrollView(child: rows),
                ),
              ),
      ),
    );
  }
}

/// A 48px menu row: a 20px icon and the label, or in a choice the label and
/// a check on the [selected] one. A label of more lines (large text) makes it
/// taller.
class TikumMenuRow extends StatelessWidget {
  const TikumMenuRow({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.alert = false,
    this.selected,
    this.maxLines = 1,
  });

  final String label;
  final VoidCallback onTap;

  /// 1 where the menu's height is worked out from [height] (the message
  /// focus view).
  final int maxLines;
  final TikumIcons? icon;
  final bool alert;
  final bool? selected;

  static const double height = 48;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      label: label,
      inMutuallyExclusiveGroup: selected == null ? null : true,
      checked: selected,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: height),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 16,
              vertical: maxLines > 1 ? 6 : 0,
            ),
            child: Row(
              children: [
                if (icon case final icon?) ...[
                  TikumIcon(
                    icon,
                    size: 20,
                    color: alert ? colors.alertText : colors.inkMuted,
                  ),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: Text(
                    label,
                    maxLines: maxLines,
                    overflow: TextOverflow.ellipsis,
                    style: TikumText.body14Medium.copyWith(
                      fontSize: 14.5,
                      color: alert ? colors.alertText : colors.ink,
                    ),
                  ),
                ),
                if (selected case final selected?) ...[
                  const SizedBox(width: 14),
                  Opacity(
                    opacity: selected ? 1 : 0,
                    child: TikumIcon(
                      TikumIcons.check,
                      size: 18,
                      color: colors.accent,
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

/// A 48px round icon button whose menu grows out of it ([showTikumMenu]);
/// the button stays lit while the menu is open. [actions] is read when it's
/// tapped. Null: the button does nothing.
class TikumMenuButton extends StatefulWidget {
  const TikumMenuButton({
    super.key,
    required this.icon,
    required this.label,
    required this.actions,
  });

  final TikumIcons icon;
  final String label;
  final List<TikumMenuAction> Function()? actions;

  @override
  State<TikumMenuButton> createState() => _TikumMenuButtonState();
}

class _TikumMenuButtonState extends State<TikumMenuButton> {
  bool _open = false;

  Future<void> _show() async {
    setState(() => _open = true);
    final action = await showTikumMenu<VoidCallback>(
      context,
      label: 'Options',
      items: widget.actions!(),
    );
    if (mounted) setState(() => _open = false);
    action?.call();
  }

  @override
  Widget build(BuildContext context) {
    final tap = widget.actions == null ? null : _show;
    return Semantics(
      button: true,
      enabled: tap != null,
      expanded: tap == null ? null : _open,
      label: widget.label,
      onTap: tap,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: TikumMotion.fadeOf(context, TikumMotion.short),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: context.colors.surfaceMuted.withValues(alpha: _open ? 1 : 0),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: tap,
            customBorder: const CircleBorder(),
            child: SizedBox.square(
              dimension: 48,
              child: Center(child: TikumIcon(widget.icon)),
            ),
          ),
        ),
      ),
    );
  }
}
