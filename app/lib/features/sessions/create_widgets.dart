import 'dart:async' show Timer;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart' show dayTimeLabel;
import '../../core/models/models.dart' show Area, Category;
import '../../core/motion.dart';
import '../../core/providers.dart' show categoriesProvider;
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/metadata.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/touch_target.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/motion_widgets.dart';
import 'host_pickers.dart';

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
    this.compact = false,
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

  /// Half a row wide: no chevron, and a value too long for the box (large
  /// text) wraps, so the time is never cut off.
  final bool compact;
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
                    maxLines: compact ? 3 : 1,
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
          if (!compact) ...[
            const SizedBox(width: 8),
            TikumIcon(
              TikumIcons.chevronRight,
              size: 18,
              color: colors.inkMuted,
            ),
          ],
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
        const SizedBox(height: TikumSpace.xs),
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
                      container: true,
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

/// A form label with an optional NEW SESSION style tag after it.
class _TaggedLabel extends StatelessWidget {
  const _TaggedLabel(this.text, {this.tagLabel});

  final String text;
  final String? tagLabel;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SessionFormLabel(text),
        if (tagLabel case final tag?) ...[
          const SizedBox(width: 6),
          TikumTag(tag, style: TikumTagStyle.accent),
        ],
      ],
    );
  }
}

/// The message line under a group of chips: an error (announced), else
/// [helper].
Widget _messageLine(BuildContext context, {String? error, String? helper}) {
  final text = error ?? helper;
  if (text == null) return const SizedBox.shrink();
  return Padding(
    padding: const EdgeInsets.only(top: TikumSpace.xs),
    child: Semantics(
      liveRegion: error != null,
      child: Text(
        text,
        style: error != null
            ? TikumText.body11.copyWith(color: context.colors.alertText)
            : TikumText.body12.copyWith(color: context.colors.inkMuted),
      ),
    ),
  );
}

/// Category chips of the session forms: one tap, no sheet.
class SessionCategoryChips extends ConsumerWidget {
  const SessionCategoryChips({
    super.key,
    required this.selected,
    required this.onSelected,
    this.errorText,
    this.tagLabel,
  });

  final Category? selected;
  final ValueChanged<Category> onSelected;
  final String? errorText;
  final String? tagLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categories = ref.watch(categoriesProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TaggedLabel('Category', tagLabel: tagLabel),
        const SizedBox(height: TikumSpace.sm),
        // The device copy stays on screen while they load, and offline.
        categories.when(
          skipLoadingOnReload: true,
          skipError: true,
          data: (list) => Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final c in list)
                TikumChip(
                  label: c.name,
                  selected: c.id == selected?.id,
                  style: TikumChipStyle.category,
                  categorySlug: c.slug,
                  onTap: () => onSelected(c),
                ),
            ],
          ),
          loading: () => const SizedBox(height: 32),
          error: (_, _) => Row(
            children: [
              const Expanded(
                child: TikumErrorLine("Couldn't load the categories"),
              ),
              TikumTextButton(
                label: 'Try again',
                onPressed: () => ref.invalidate(categoriesProvider),
              ),
            ],
          ),
        ),
        _messageLine(context, error: errorText),
      ],
    );
  }
}

/// Start and end of the session forms, side by side (Figma 6a, 10a), in
/// Asia/Jakarta time. Start asks for a day and a time, End for a time only.
class SessionWhenFields extends StatelessWidget {
  const SessionWhenFields({
    super.key,
    required this.start,
    required this.end,
    required this.onChanged,
    this.onStartTouched,
    this.startError,
    this.endError,
    this.startKey,
    this.endKey,
    this.unset = false,
  });

  final DateTime start;
  final DateTime end;

  /// No date and time chosen yet (an expired draft): both boxes show their
  /// hint, and [start] and [end] are only where a pick starts from.
  final bool unset;
  final void Function(DateTime start, DateTime end) onChanged;
  final VoidCallback? onStartTouched;
  final String? startError;
  final String? endError;
  final Key? startKey;
  final Key? endKey;

  /// A new start moves the end with it, so the session stays as long.
  Future<void> _pickStart(BuildContext context) async {
    onStartTouched?.call();
    final picked = await pickJakartaDateTime(context, start);
    if (picked == null || !context.mounted) return;
    final length = end.difference(start);
    onChanged(
      picked,
      picked.add(length > Duration.zero ? length : const Duration(hours: 2)),
    );
  }

  Future<void> _pickEnd(BuildContext context) async {
    final picked = await pickJakartaEndTime(
      context,
      start: start,
      current: end,
    );
    if (picked != null && context.mounted) onChanged(start, picked);
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Expanded(
          child: SessionPickerField(
            key: startKey,
            label: 'Start time',
            value: unset ? null : dayTimeLabel(start),
            hint: 'Choose a time',
            errorText: startError,
            compact: true,
            onTap: () => _pickStart(context),
          ),
        ),
        Expanded(
          child: SessionPickerField(
            key: endKey,
            label: 'End time',
            value: unset ? null : dayTimeLabel(end),
            hint: 'Choose a time',
            errorText: endError,
            compact: true,
            // The end's day comes from the start, so that is picked first.
            onTap: () => unset ? _pickStart(context) : _pickEnd(context),
          ),
        ),
      ],
    );
  }
}

/// Count field of the session forms: a number box with − and + that step
/// by 1 within [min]..[max]. Typing stays possible; the form checks it.
class SessionCountField extends StatelessWidget {
  const SessionCountField({
    super.key,
    required this.label,
    required this.controller,
    required this.min,
    required this.max,
    required this.onChanged,
    this.onTap,
    this.errorText,
    this.helperText,
  });

  final String label;
  final TextEditingController controller;
  final int min;
  final int max;
  final ValueChanged<String> onChanged;
  final VoidCallback? onTap;
  final String? errorText;
  final String? helperText;

  void _step(int by) {
    final current = int.tryParse(controller.text.trim()) ?? min - by;
    controller.text = '${(current + by).clamp(min, max)}';
    onChanged(controller.text);
  }

  @override
  Widget build(BuildContext context) {
    return TikumTextField(
      label: label,
      controller: controller,
      keyboardType: TextInputType.number,
      errorText: errorText,
      helperText: helperText,
      onTap: onTap,
      onChanged: onChanged,
      trailing: ValueListenableBuilder(
        valueListenable: controller,
        builder: (context, value, _) {
          final n = int.tryParse(value.text.trim());
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _StepButton(
                icon: TikumIcons.minus,
                label: 'Decrease $label',
                onTap: n != null && n <= min ? null : () => _step(-1),
              ),
              _StepButton(
                icon: TikumIcons.plus,
                label: 'Increase $label',
                onTap: n != null && n >= max ? null : () => _step(1),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// One step per tap; held, it keeps stepping until the limit.
class _StepButton extends StatefulWidget {
  const _StepButton({required this.icon, required this.label, this.onTap});

  final TikumIcons icon;
  final String label;

  /// Null at the limit.
  final VoidCallback? onTap;

  @override
  State<_StepButton> createState() => _StepButtonState();
}

class _StepButtonState extends State<_StepButton> {
  static const _every = Duration(milliseconds: 90);

  Timer? _repeat;

  void _start(LongPressStartDetails _) {
    widget.onTap?.call();
    _repeat = Timer.periodic(_every, (_) {
      final step = widget.onTap;
      step == null ? _stop() : step();
    });
  }

  void _stop() {
    _repeat?.cancel();
    _repeat = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final onTap = widget.onTap;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: widget.label,
      excludeSemantics: true,
      onTap: onTap,
      child: TikumTouchTarget(
        child: GestureDetector(
          onLongPressStart: onTap == null ? null : _start,
          onLongPressEnd: (_) => _stop(),
          onLongPressCancel: _stop,
          child: InkResponse(
            onTap: onTap,
            radius: 20,
            child: SizedBox.square(
              dimension: 40,
              child: Center(
                child: TikumIcon(
                  widget.icon,
                  size: 18,
                  color: onTap == null ? colors.inkSubtle : colors.ink,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What the privacy option means, under the Privacy control.
String privacyHint(String privacy) => switch (privacy) {
  'request' => 'You approve each person',
  'friend_only' => 'Only your friends can see and join',
  _ => 'Anyone can join',
};

/// The folded More options values: "1 hour before start · Auto-cancel off
/// · 0 reserved".
List<String> moreOptionsSummary({
  required int deadlineHours,
  required bool autoCancel,
  required String reserved,
}) => [
  deadlineLabel(deadlineHours),
  "Auto-cancel ${autoCancel ? 'on' : 'off'}",
  '${int.tryParse(reserved.trim()) ?? 0} reserved',
];

/// The fields under More options that can show an error.
const Set<String> _moreOptionsFields = {'reserved', 'deadline'};

/// Whether an error is under More options, which has to open for it.
bool hasMoreOptionsError(Map<String, String> errors) =>
    errors.keys.any(_moreOptionsFields.contains);

/// [scrollToFirstError] of the session forms. When More options [opens] and
/// the first error is in it (its fields are the form's last), this waits
/// until it's open: the page can't scroll past the length it still has.
Future<void> scrollToSessionError(
  BuildContext context,
  Map<String, String> errors,
  List<(bool hasError, GlobalKey key)> fields, {
  required bool opens,
}) async {
  if (opens && errors.keys.every(_moreOptionsFields.contains)) {
    await Future<void>.delayed(TikumMotion.of(context, TikumMotion.medium));
    if (!context.mounted) return;
  }
  await scrollToFirstError(context, fields);
}

/// "More options" of the session forms: the rarely changed fields, folded
/// under a row that shows their values ([summary]).
class SessionMoreOptions extends StatelessWidget {
  const SessionMoreOptions({
    super.key,
    required this.open,
    required this.onToggle,
    required this.summary,
    required this.children,
  });

  final bool open;
  final VoidCallback onToggle;
  final List<String> summary;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: open,
          child: InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: TikumSpace.xs,
                        children: [
                          const Text(
                            'More options',
                            style: TikumText.body14Medium,
                          ),
                          TikumMetaLines(
                            summary,
                            extraIcon: TikumIcons.users,
                            style: TikumText.body12.copyWith(
                              color: colors.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  AnimatedRotation(
                    turns: open ? 0.25 : 0,
                    duration: TikumMotion.of(context, TikumMotion.short),
                    curve: TikumMotion.standard,
                    child: TikumIcon(
                      TikumIcons.chevronRight,
                      size: 18,
                      color: colors.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        TikumCollapsible(
          collapsed: !open,
          child: Padding(
            padding: const EdgeInsets.only(
              top: TikumSpace.sm,
              bottom: TikumSpace.xs,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: TikumSpace.lg,
              children: children,
            ),
          ),
        ),
      ],
    );
  }
}

/// "Kebayoran Lama, South Jakarta" (area rows).
String areaRowDetail(Area a) => '${a.district}, ${a.city}';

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
