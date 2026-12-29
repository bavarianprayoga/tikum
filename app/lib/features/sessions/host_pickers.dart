import 'package:material_ui/material_ui.dart';

import '../../core/clock.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/host_widgets.dart' show TikumToggleRow;
import '../../core/widgets/inputs.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/rows.dart';

/// Fields shared by the host screens (session forms, reschedule sheet).
/// Every time is picked and shown as Asia/Jakarta wall-clock time.

/// Hours before the start the confirmation deadline can be set to.
const List<int> deadlineHourOptions = [1, 2, 3, 6, 12, 24];

/// "1 hour before start", "24 hours before start".
String deadlineLabel(int hours) =>
    hours == 1 ? '1 hour before start' : '$hours hours before start';

/// Whole hours between [deadline] and [start], at least 1.
int deadlineHoursOf(DateTime start, DateTime deadline) {
  final hours = (start.difference(deadline).inMinutes / 60).round();
  return hours < 1 ? 1 : hours;
}

/// The moment of a Jakarta wall-clock date and time.
DateTime fromJakartaFields(
  int year,
  int month,
  int day,
  int hour,
  int minute,
) => DateTime.utc(year, month, day, hour, minute).subtract(jakartaOffset);

Widget _twentyFourHours(BuildContext context, Widget? child) => MediaQuery(
  data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
  child: child ?? const SizedBox.shrink(),
);

/// Date picker on [current]'s day; the result keeps [current]'s time. Days
/// before today (Jakarta) cannot be picked. Null when cancelled.
Future<DateTime?> pickJakartaDate(
  BuildContext context,
  DateTime current,
) async {
  final j = toJakarta(current);
  final today = toJakarta(tikumNow());
  final first = DateTime(today.year, today.month, today.day);
  final last = DateTime(today.year + 1, today.month, today.day);
  var initialDate = DateTime(j.year, j.month, j.day);
  if (initialDate.isBefore(first)) initialDate = first;
  if (initialDate.isAfter(last)) initialDate = last;

  final date = await showDatePicker(
    context: context,
    initialDate: initialDate,
    firstDate: first,
    lastDate: last,
  );
  if (date == null) return null;
  return fromJakartaFields(date.year, date.month, date.day, j.hour, j.minute);
}

/// Time picker on [current]'s day. Null when cancelled.
Future<DateTime?> pickJakartaTime(
  BuildContext context,
  DateTime current,
) async {
  final j = toJakarta(current);
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay(hour: j.hour, minute: j.minute),
    builder: _twentyFourHours,
  );
  if (time == null) return null;
  return fromJakartaFields(j.year, j.month, j.day, time.hour, time.minute);
}

/// Date picker then time picker, starting at [initial]. An earlier time
/// today can be picked, so the caller shows the "already passed" error.
/// Null when cancelled.
Future<DateTime?> pickJakartaDateTime(
  BuildContext context,
  DateTime initial,
) async {
  final day = await pickJakartaDate(context, initial);
  if (day == null || !context.mounted) return null;
  return pickJakartaTime(context, day);
}

/// Time picker for an end time on the start's day (the next day when the
/// picked time is not after the start). Null when cancelled.
Future<DateTime?> pickJakartaEndTime(
  BuildContext context, {
  required DateTime start,
  required DateTime current,
}) async {
  final c = toJakarta(current);
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay(hour: c.hour, minute: c.minute),
    builder: _twentyFourHours,
  );
  if (time == null) return null;
  final s = toJakarta(start);
  var end = fromJakartaFields(s.year, s.month, s.day, time.hour, time.minute);
  if (!end.isAfter(start)) end = end.add(const Duration(days: 1));
  return end;
}

/// Sheet with the deadline options; returns the picked hours or null.
Future<int?> pickDeadlineHours(BuildContext context, int current) {
  final options = {...deadlineHourOptions, current}.toList()..sort();
  return showTikumSheet<int>(
    context,
    builder: (sheetContext) => TikumSheet(
      title: 'Confirmation deadline',
      subtitle: 'At least 1 hour before the start',
      children: [
        for (final hours in options)
          TikumRadioRow(
            label: deadlineLabel(hours),
            selected: hours == current,
            onTap: () => Navigator.of(sheetContext).pop(hours),
          ),
      ],
    ),
  );
}

/// The auto-cancel switch of the session forms and the reschedule sheet.
class AutoCancelRow extends StatelessWidget {
  const AutoCancelRow({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => TikumToggleRow(
    label: 'Auto-cancel if too few join',
    description: "Cancel if the minimum isn't reached by the deadline",
    value: value,
    onChanged: onChanged,
  );
}

/// Read-only TikumTextField of the reschedule sheet that shows [value] and
/// calls [onTap] (time and deadline pickers).
class HostPickerField extends StatefulWidget {
  const HostPickerField({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
    this.errorText,
  });

  final String label;
  final String? value;
  final String? errorText;
  final VoidCallback? onTap;

  @override
  State<HostPickerField> createState() => _HostPickerFieldState();
}

class _HostPickerFieldState extends State<HostPickerField>
    with SingleTickerProviderStateMixin {
  late final TextEditingController _controller = TextEditingController(
    text: widget.value ?? '',
  );

  /// The value shown before the last change, fading out while [_swap] runs.
  String? _previous;

  /// Runs 0 → 1 (short) when the value changes; starts finished.
  late final AnimationController _swap = AnimationController(
    vsync: this,
    duration: TikumMotion.short,
    value: 1,
  );

  @override
  void didUpdateWidget(HostPickerField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) {
      _previous = oldWidget.value;
      _controller.text = widget.value ?? '';
      _swap
        ..duration = TikumMotion.fadeOf(context, TikumMotion.short)
        ..forward(from: 0);
    }
  }

  @override
  void dispose() {
    _swap.dispose();
    _controller.dispose();
    super.dispose();
  }

  /// The new value rises 4 px into place and fades in while the old one
  /// fades out upwards, gone halfway through (only fades under reduced
  /// motion).
  Widget _crossfade(Widget field) {
    final rise = TikumMotion.reduced(context) ? 0.0 : 4.0;
    final style = TikumText.body14.copyWith(
      height: 20 / 14,
      color: context.colors.ink,
    );
    return AnimatedBuilder(
      animation: _swap,
      child: field,
      builder: (context, field) {
        final t = _swap.value;
        final movedIn = TikumMotion.enter.transform(t);
        final movedOut = TikumMotion.exit.transform(t);
        final old = _previous;
        return Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [
            if (old != null && old.isNotEmpty && _swap.isAnimating)
              Positioned.fill(
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: Opacity(
                      opacity: TikumMotion.fadeAway.transform(1 - t),
                      child: Transform.translate(
                        offset: Offset(0, -rise * movedOut),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            old,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: style,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            Opacity(
              opacity: TikumMotion.fade.transform(t),
              child: Transform.translate(
                offset: Offset(0, rise * (1 - movedIn)),
                child: field,
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // A value that moves (End after picking Start) crossfades and tints the
    // border for 400 ms.
    return TikumChangeFlash(
      value: widget.value,
      builder: (context, flashing) => TikumTextField(
        label: widget.label,
        controller: _controller,
        errorText: widget.errorText,
        readOnly: true,
        onTap: widget.onTap,
        highlightColor: flashing ? TikumChangeFlash.tintOf(context) : null,
        fieldWrapper: _crossfade,
      ),
    );
  }
}
