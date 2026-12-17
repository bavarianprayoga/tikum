import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/clock.dart';
import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/menu.dart';
import 'filter_sheet.dart';

/// The Time chip's presets: name, start, end (null: 23:59, no end bound).
const List<(String, String, String?)> _timePresets = [
  ('Morning', '05:00', '12:00'),
  ('Afternoon', '12:00', '17:00'),
  ('Evening', '17:00', null),
];

/// The category page's filter row (app-structure.md § Discover). The first
/// chip opens the whole Filter sheet and counts the filters that are on.
/// Every other chip edits only its own filter, and Open slots turns on and
/// off with a tap. [onChanged] gets the edited query.
class FilterBar extends ConsumerWidget {
  const FilterBar({super.key, required this.query, required this.onChanged});

  final SessionQuery query;
  final ValueChanged<SessionQuery> onChanged;

  /// The space above and below the chips inside the bar.
  static const double touchRoom = 8;

  bool get _hasTime => query.timeFrom != null || query.timeTo != null;
  bool get _hasFee => query.feeMin != null || query.feeMax != null;

  /// A distance other than the default [defaultDistanceKm].
  bool get _hasDistance =>
      query.maxDistanceKm != null && query.maxDistanceKm != defaultDistanceKm;

  /// The filters that narrow the list: a time range counts once, and the
  /// distance only when it isn't the default.
  int get _count => [
    query.date != null,
    _hasTime,
    _hasDistance,
    query.districtCode != null,
    _hasFee,
    query.hasSlots,
  ].where((on) => on).length;

  Future<void> _apply(BuildContext context, Future<SessionQuery?> edit) async {
    final next = await edit;
    if (next != null && context.mounted) onChanged(next);
  }

  /// A menu of [options] under the chip of [chip], so the results stay in
  /// view; null when it was closed without a pick.
  static Future<int?> _choose(
    BuildContext chip,
    String name,
    int selected,
    List<(int, String)> options,
  ) => showTikumMenu<int>(
    chip,
    label: name,
    items: [
      for (final (value, label) in options)
        TikumMenuItem(value: value, label: label, selected: value == selected),
    ],
  );

  // ---------------------------------------------------------------- date

  /// The Jakarta day [offset] days from today, stored as the filter sheet
  /// stores a picked day (05:00 UTC = 12:00 in Jakarta).
  static DateTime _day(int offset) {
    final j = toJakarta(tikumNow());
    return DateTime.utc(j.year, j.month, j.day + offset, 5);
  }

  static bool _sameDay(DateTime a, DateTime b) {
    final x = toJakarta(a);
    final y = toJakarta(b);
    return x.year == y.year && x.month == y.month && x.day == y.day;
  }

  String _dateLabel() {
    final date = query.date;
    if (date == null) return 'Any date';
    if (_sameDay(date, _day(0))) return 'Today';
    if (_sameDay(date, _day(1))) return 'Tomorrow';
    return dayLabel(date);
  }

  Future<SessionQuery?> _editDate(BuildContext context) async {
    final date = query.date;
    final today = _day(0);
    final tomorrow = _day(1);
    final selected = date == null
        ? 0
        : _sameDay(date, today)
        ? 1
        : _sameDay(date, tomorrow)
        ? 2
        : 3;
    final picked = await _choose(context, 'Date', selected, [
      (0, 'Any date'),
      (1, 'Today'),
      (2, 'Tomorrow'),
      (3, selected == 3 ? dayLabel(date!) : 'Pick a date'),
    ]);
    if (picked == null || !context.mounted) return null;
    if (picked == 3) return pickDate(context, query);
    return query.copyWith(date: [null, today, tomorrow][picked]);
  }

  // ---------------------------------------------------------------- time

  /// Index in [_timePresets] of the set range, or null.
  int? _timePreset() {
    for (final (i, (_, from, to)) in _timePresets.indexed) {
      if (query.timeFrom == from && query.timeTo == to) return i;
    }
    return null;
  }

  String _timeRange() =>
      '${query.timeFrom ?? '00:00'}–${query.timeTo ?? '23:59'}';

  String _timeLabel() {
    final preset = _timePreset();
    if (preset != null) return _timePresets[preset].$1;
    return _hasTime ? _timeRange() : 'Any time';
  }

  Future<SessionQuery?> _editTime(BuildContext context) async {
    final preset = _timePreset();
    final custom = _timePresets.length + 1;
    final selected = !_hasTime ? 0 : (preset == null ? custom : preset + 1);
    final picked = await _choose(context, 'Time', selected, [
      (0, 'Any time'),
      for (final (i, (name, from, to)) in _timePresets.indexed)
        (i + 1, '$name · $from–${to ?? '23:59'}'),
      (
        custom,
        _hasTime && preset == null
            ? 'Custom · ${_timeRange()}'
            : 'Custom range',
      ),
    ]);
    if (picked == null || !context.mounted) return null;
    if (picked == 0) return query.copyWith(timeFrom: null, timeTo: null);
    if (picked == custom) {
      return showFilterSheet(context, initial: query, only: FilterSection.time);
    }
    final (_, from, to) = _timePresets[picked - 1];
    return query.copyWith(timeFrom: from, timeTo: to);
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = _count;
    final km = query.maxDistanceKm?.round();
    final area = districtNameIn(
      ref.watch(districtsProvider).value,
      query.districtCode,
    );

    // A screen reader hears the filter's name before its value ("Fee
    // filter, Free"): the value alone doesn't say what it sets.
    Widget menu(
      String name,
      String label,
      bool selected,
      Future<SessionQuery?> Function(BuildContext chip) edit,
    ) => MergeSemantics(
      child: Semantics(
        label: '$name filter',
        child: Builder(
          builder: (chip) => TikumChip(
            label: label,
            selected: selected,
            trailingIcon: TikumIcons.caretDown,
            onTap: () => _apply(context, edit(chip)),
          ),
        ),
      ),
    );

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      // Room for the chips' 48px touch areas; the page's gaps are smaller
      // by as much.
      padding: const EdgeInsets.symmetric(vertical: touchRoom),
      child: Row(
        spacing: 8,
        children: [
          TikumChip(
            label: count == 0 ? 'Filters' : 'Filters · $count',
            icon: TikumIcons.filter,
            selected: false,
            onTap: () =>
                _apply(context, showFilterSheet(context, initial: query)),
          ),
          menu('Date', _dateLabel(), query.date != null, _editDate),
          menu('Time', _timeLabel(), _hasTime, _editTime),
          menu(
            'Distance',
            km == null ? 'Any distance' : 'Within $km km',
            _hasDistance,
            (_) => showFilterSheet(
              context,
              initial: query,
              only: FilterSection.distance,
            ),
          ),
          menu(
            'Area',
            area ?? 'Area',
            query.districtCode != null,
            (_) => pickArea(context, ref, query),
          ),
          menu(
            'Fee',
            feeLabel(query) ?? 'Fee',
            _hasFee,
            (_) => showFilterSheet(
              context,
              initial: query,
              only: FilterSection.fee,
            ),
          ),
          TikumChip(
            label: 'Open slots',
            selected: query.hasSlots,
            onTap: () => onChanged(query.copyWith(hasSlots: !query.hasSlots)),
          ),
        ],
      ),
    );
  }
}
