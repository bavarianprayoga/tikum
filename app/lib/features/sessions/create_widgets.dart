import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart' show Area;
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/motion_widgets.dart';

/// Picker field of the create form and the location details (Figma 6a, 6h):
/// the TikumTextField look (label, 42px box, chevron, error / helper line)
/// with a value, an optional sub-value line under it and an optional
/// leading widget (cover thumbnail). Tapping the box calls [onTap].
class SessionPickerField extends StatelessWidget {
  const SessionPickerField({
    super.key,
    required this.label,
    this.value,
    this.hint,
    this.subValue,
    this.leading,
    this.errorText,
    this.helperText,
    required this.onTap,
  });

  final String label;

  /// Shown in Ink; null shows [hint] in Ink muted.
  final String? value;
  final String? hint;
  final String? subValue;
  final Widget? leading;
  final String? errorText;
  final String? helperText;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // A value that moves (End after picking Start) crossfades and tints the
    // border briefly.
    return TikumChangeFlash(value: value, builder: _build);
  }

  Widget _build(BuildContext context, bool flashing) {
    final hasError = errorText != null;
    final message = hasError ? errorText : helperText;
    final colors = context.colors;
    final textStyle = TikumText.body14.copyWith(height: 20 / 14);
    final shown = value ?? hint ?? '';

    final box = AnimatedContainer(
      duration: TikumMotion.of(context, TikumMotion.short),
      curve: TikumMotion.standard,
      constraints: const BoxConstraints(minHeight: 42),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: hasError
              ? TikumColors.alert
              : flashing
              ? TikumChangeFlash.tintOf(context)
              : colors.border,
        ),
      ),
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 8)],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TikumValueSwitcher(
                  value: shown,
                  child: Text(
                    shown,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: value == null
                        ? textStyle.copyWith(color: colors.inkMuted)
                        : textStyle,
                  ),
                ),
                if (subValue != null)
                  Text(
                    subValue!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TikumText.body12.copyWith(color: colors.inkMuted),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TikumIcon(TikumIcons.chevronRight, size: 18, color: colors.inkMuted),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TikumText.body12Medium.copyWith(color: colors.inkMuted),
        ),
        const SizedBox(height: 5),
        Semantics(
          button: true,
          enabled: onTap != null,
          label: label,
          value: [shown, ?subValue].join(', '),
          excludeSemantics: true,
          onTap: onTap,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: box,
          ),
        ),
        // The message line grows in under the box, and a helper turns into
        // an error in place (as in TikumTextField).
        TikumAnimatedSize(
          duration: TikumMotion.of(context, TikumMotion.short),
          curve: TikumMotion.enter,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: TikumMotion.fadeOf(context, TikumMotion.short),
            reverseDuration: TikumMotion.fadeOf(
              context,
              const Duration(milliseconds: 100),
            ),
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
                    padding: const EdgeInsets.only(top: 5),
                    // A new error is announced as soon as it appears.
                    child: Semantics(
                      container: true,
                      liveRegion: hasError,
                      child: Text(
                        message,
                        style: TikumText.body11.copyWith(
                          color: hasError ? TikumColors.alert : colors.inkMuted,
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

/// Small label above a segmented control ("Fee type", "Privacy").
class SessionFormLabel extends StatelessWidget {
  const SessionFormLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TikumText.body12Medium.copyWith(color: context.colors.inkMuted),
    );
  }
}

/// "Kebayoran Lama · South Jakarta" (area rows).
String areaRowDetail(Area a) => '${a.district} · ${a.city}';

/// "Kebayoran Lama, South Jakarta" (venue sheet, location sub-values).
String areaDistrictCity(Area a) => '${a.district}, ${a.city}';

/// Parses a rupiah amount typed by the host: "50000", "50.000", "Rp50k",
/// "62.5k", "1,5jt". Returns null when it is not a number.
int? parseRupiah(String text) {
  var t = text.trim().toLowerCase().replaceAll(' ', '');
  if (t.startsWith('rp')) t = t.substring(2);
  if (t.isEmpty) return null;
  var multiplier = 1;
  if (t.endsWith('jt')) {
    multiplier = 1000000;
    t = t.substring(0, t.length - 2);
  } else if (t.endsWith('k')) {
    multiplier = 1000;
    t = t.substring(0, t.length - 1);
  }
  if (multiplier == 1) {
    return int.tryParse(t.replaceAll('.', '').replaceAll(',', ''));
  }
  final value = double.tryParse(t.replaceAll(',', '.'));
  return value == null ? null : (value * multiplier).round();
}
