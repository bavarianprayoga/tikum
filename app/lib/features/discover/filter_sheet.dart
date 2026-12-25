import 'dart:math' show max;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/clock.dart';
import '../../core/format.dart';
import '../../core/models/models.dart' show District;
import '../../core/providers.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/metadata.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/rows.dart';
import '../../core/widgets/motion_widgets.dart';
import 'area_sheet.dart';

/// The API requires the entire session to fit. Two hours of overlap keep
/// a two-hour session visible even if it crosses a group boundary.
const List<(String, String, String?)> timeGroups = [
  ('Morning', '05:00', '13:00'),
  ('Afternoon', '11:00', '19:00'),
  ('Evening', '17:00', null),
];

/// The Jakarta day [offset] days from today, stored as the filter sheet
/// stores a picked day (05:00 UTC = 12:00 in Jakarta).
DateTime filterDay(int offset) {
  final j = toJakarta(tikumNow());
  return DateTime.utc(j.year, j.month, j.day + offset, 5);
}

bool sameFilterDay(DateTime a, DateTime b) {
  final x = toJakarta(a);
  final y = toJakarta(b);
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

/// Name of the district [code] in [districts] (from [districtsProvider]),
/// or null when the code is unknown or the districts are not loaded yet.
String? districtNameIn(List<District>? districts, String? code) {
  for (final district in districts ?? const <District>[]) {
    if (district.code == code) return district.name;
  }
  return null;
}

/// The number of filters of a keyword search [query] that are on: a time
/// range counts once. The category page has its own count (FilterBar).
int filterCount(SessionQuery query) => [
  query.categoryId != null,
  query.date != null,
  query.timeFrom != null || query.timeTo != null,
  query.maxDistanceKm != null,
  query.districtCode != null,
  query.feeMin != null || query.feeMax != null,
  query.hasSlots,
].where((on) => on).length;

/// Default distance after Reset (km), on a category page.
const int defaultDistanceKm = 8;

/// The distance a fresh search starts with: [defaultDistanceKm] when the
/// API has an origin (the caller's home district), else none, as GET
/// /sessions answers `400 LOCATION_REQUIRED` without one.
double? defaultDistanceFor(WidgetRef ref) =>
    ref.read(meProvider).value?.homeDistrict == null
    ? null
    : defaultDistanceKm.toDouble();

/// The empty-state body for a failed search: the API's reason when the
/// user can fix it (no location), else "Try again in a moment"
String searchErrorBody(Object error) =>
    error is TikumApiException && error.code == 'LOCATION_REQUIRED'
    ? error.message
    : 'Try again in a moment';

/// The slider's right end: "Over 20 km" = no distance limit.
const int _anyDistanceKm = 20;

/// The fee slider's ends and step (Rupiah). Free and "Rp200k+" (no maximum)
/// are chips beside it.
const int _feeFloor = 1000;
const int _feeCeiling = 200000;
const int _feeStep = 1000;

/// The fee filter of [query] in words ("Free", "Up to Rp50k", "Rp200k+",
/// "Rp25k–Rp100k"), or null when it has none.
String? feeLabel(SessionQuery query) {
  final min = query.feeMin;
  final max = query.feeMax;
  if (min == null && max == null) return null;
  if (min == null) {
    return max == 0 ? 'Free' : 'Up to ${formatRupiahShort(max!)}';
  }
  if (max == null) return '${formatRupiahShort(min)}+';
  return '${formatRupiahShort(min)}–${formatRupiahShort(max)}';
}

/// A filter the sheet can show on its own ([showFilterSheet] `only`).
enum FilterSection {
  time('Time'),
  distance('Distance'),
  fee('Fee');

  const FilterSection(this.title);
  final String title;
}

/// Opens the 5c FilterSheet and returns the edited query, or null when the
/// sheet was dismissed. [showCategory] adds the Category section (keyword
/// search). Reset keeps [SessionQuery.q] and, without the Category section,
/// the category of [initial]. With [only], the sheet shows that section
/// alone, titled with its name, and Reset clears only it.
Future<SessionQuery?> showFilterSheet(
  BuildContext context, {
  required SessionQuery initial,
  bool showCategory = false,
  FilterSection? only,
}) {
  return showTikumSheet<SessionQuery>(
    context,
    builder: (context) =>
        FilterSheet(initial: initial, showCategory: showCategory, only: only),
  );
}

/// [query] with the day picked in the date picker (today to 90 days on),
/// or null when the picker was closed.
Future<SessionQuery?> pickDate(BuildContext context, SessionQuery query) async {
  final today = toJakarta(tikumNow());
  final first = DateTime(today.year, today.month, today.day);
  var initial = first;
  if (query.date != null) {
    final j = toJakarta(query.date!);
    final chosen = DateTime(j.year, j.month, j.day);
    if (!chosen.isBefore(first)) initial = chosen;
  }
  final picked = await showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: first,
    lastDate: first.add(const Duration(days: 90)),
    builder: (context, child) => Theme(
      data: Theme.of(context).copyWith(
        colorScheme: Theme.of(context).colorScheme.copyWith(
          brightness: Theme.of(context).brightness,
          primary: context.colors.accent,
          onPrimary: context.colors.onAccent,
          surface: context.colors.surface,
          onSurface: context.colors.ink,
        ),
        datePickerTheme: DatePickerThemeData(
          backgroundColor: context.colors.surface,
        ),
      ),
      child: child!,
    ),
  );
  if (picked == null) return null;
  // 05:00 UTC = 12:00 in Jakarta, so the Jakarta calendar day is the
  // picked day whatever the device time zone is.
  return query.copyWith(
    date: DateTime.utc(picked.year, picked.month, picked.day, 5),
  );
}

/// [query] with the kecamatan picked from the list ("Any area" clears it),
/// or null when the list was closed or the districts failed to load (a
/// toast says why).
Future<SessionQuery?> pickArea(
  BuildContext context,
  WidgetRef ref,
  SessionQuery query,
) async {
  final List<District> districts;
  try {
    // A failed load is kept like an answer: ask again.
    if (ref.read(districtsProvider).hasError) ref.invalidate(districtsProvider);
    districts = await readAnswer(ref, districtsProvider.future);
  } on TikumApiException catch (e) {
    if (context.mounted) showTikumToast(context, e.message);
    return null;
  }
  if (!context.mounted) return null;
  final picked = await showAreaSheet(
    context,
    districts: districts,
    selected: query.districtCode,
  );
  if (picked == null) return null;
  return query.copyWith(districtCode: picked.$1);
}

class FilterSheet extends ConsumerStatefulWidget {
  const FilterSheet({
    super.key,
    required this.initial,
    this.showCategory = false,
    this.only,
  });

  final SessionQuery initial;
  final bool showCategory;
  final FilterSection? only;

  @override
  ConsumerState<FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends ConsumerState<FilterSheet> {
  late SessionQuery _query = widget.initial;
  final _start = TextEditingController();
  final _end = TextEditingController();
  final _area = TextEditingController();

  @override
  void initState() {
    super.initState();
    _syncFields();
  }

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    _area.dispose();
    super.dispose();
  }

  void _syncFields() {
    _start.text = _query.timeFrom ?? 'Any';
    _end.text = _query.timeTo ?? 'Any';
    _area.text =
        districtNameIn(
          ref.read(districtsProvider).value,
          _query.districtCode,
        ) ??
        'Any area';
  }

  void _update(SessionQuery next) {
    setState(() {
      _query = next;
      _syncFields();
    });
  }

  /// A range that ends before it starts, which the API refuses (sessions.md
  /// § GET /sessions).
  String? get _timeError => switch ((_query.timeFrom, _query.timeTo)) {
    (final from?, final to?) when from.compareTo(to) > 0 =>
      endBeforeStartMessage,
    _ => null,
  };

  /// Closes the sheet with the query, or shows the hours to correct.
  void _apply() {
    if (_timeError == null) return Navigator.of(context).pop(_query);
    // Folded away, they scroll into view once they have unfolded.
    if (_more || widget.only != null) return _showHours();
    setState(() => _more = true);
  }

  void _reset() {
    _custom = false;
    _update(switch (widget.only) {
      null => SessionQuery(
        q: widget.initial.q,
        categoryId: widget.showCategory ? null : widget.initial.categoryId,
        // A keyword search starts without a limit.
        maxDistanceKm: widget.showCategory ? null : defaultDistanceFor(ref),
      ),
      FilterSection.time => _query.copyWith(timeFrom: null, timeTo: null),
      FilterSection.distance => _query.copyWith(
        maxDistanceKm: defaultDistanceFor(ref),
      ),
      FilterSection.fee => _query.copyWith(feeMin: null, feeMax: null),
    });
  }

  // ------------------------------------------------------------ pickers

  Future<void> _pickDate() async {
    final next = await pickDate(context, _query);
    if (next != null && mounted) _update(next);
  }

  TimeOfDay _parseTime(String hhmm) {
    final parts = hhmm.split(':');
    return TimeOfDay(
      hour: int.tryParse(parts.first) ?? 0,
      minute: parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0,
    );
  }

  String _formatTime(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';

  /// The picker opens an end left on Any at that end of the day. OK there
  /// keeps Any: an end of 23:59 would leave out the sessions that run past
  /// midnight (sessions.md, `time_to`).
  Future<void> _pickTime({required bool start}) async {
    final any = start ? '00:00' : '23:59';
    final current = (start ? _query.timeFrom : _query.timeTo) ?? any;
    final picked = await showTimePicker(
      context: context,
      initialTime: _parseTime(current),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked == null || !mounted) return;
    final value = _formatTime(picked);
    _setTime(start: start, value == any ? null : value);
  }

  /// Sets one end of the range; null leaves it open. The fields stay, also
  /// when what's left is a preset or no range.
  void _setTime(String? value, {required bool start}) {
    _custom = true;
    _update(
      start ? _query.copyWith(timeFrom: value) : _query.copyWith(timeTo: value),
    );
  }

  Future<void> _pickArea() async {
    final next = await pickArea(context, ref, _query);
    if (next != null && mounted) _update(next);
  }

  // ------------------------------------------------------------ build

  Widget _section(String label, Widget control) {
    // A one-filter sheet's title already names its section.
    if (widget.only != null) return control;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: TikumSpace.sm,
      children: [
        Text(label, style: TikumText.body14SemiBold),
        control,
      ],
    );
  }

  Widget _categorySection() {
    final categories = ref.watch(categoriesProvider);
    final list = categories.hasValue ? categories.requireValue : const [];
    return _section(
      'Category',
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          TikumChip(
            label: 'Any category',
            selected: _query.categoryId == null,
            onTap: () => _update(_query.copyWith(categoryId: null)),
          ),
          for (final c in list)
            TikumChip(
              label: c.name,
              selected: _query.categoryId == c.id,
              onTap: () => _update(_query.copyWith(categoryId: c.id)),
            ),
        ],
      ),
    );
  }

  Widget _dateSection() {
    final date = _query.date;
    final picked =
        date != null &&
        !sameFilterDay(date, filterDay(0)) &&
        !sameFilterDay(date, filterDay(1));
    return _section(
      'Date',
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          TikumChip(
            label: 'Any date',
            selected: date == null,
            onTap: () => _update(_query.copyWith(date: null)),
          ),
          for (final (i, label) in ['Today', 'Tomorrow'].indexed)
            TikumChip(
              label: label,
              selected: date != null && sameFilterDay(date, filterDay(i)),
              onTap: () => _update(_query.copyWith(date: filterDay(i))),
            ),
          TikumChip(
            label: picked ? dayLabel(date) : 'Pick a date',
            icon: TikumIcons.calendar,
            selected: picked,
            onTap: _pickDate,
          ),
        ],
      ),
    );
  }

  bool _more = false, _custom = false;
  final _hoursKey = GlobalKey();
  String get _timeName {
    if (_custom) return 'Custom';
    if (_query.timeFrom == null && _query.timeTo == null) return 'Any time';
    for (final (name, start, end) in timeGroups) {
      if (start == _query.timeFrom && end == _query.timeTo) return name;
    }
    return 'Custom';
  }

  Widget _moreFilters() {
    final category = widget.showCategory
        ? ref
              .watch(categoriesProvider)
              .value
              ?.where((c) => c.id == _query.categoryId)
              .firstOrNull
        : null;
    final area = districtNameIn(
      ref.watch(districtsProvider).value,
      _query.districtCode,
    );
    final style = TikumText.body13.copyWith(color: context.colors.inkMuted);
    return Semantics(
      button: true,
      expanded: _more,
      child: InkWell(
        onTap: () => setState(() => _more = !_more),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('More filters', style: TikumText.body14SemiBold),
                    Text("$_timeName · ${area ?? 'Any area'}", style: style),
                    if (widget.showCategory)
                      TikumMetaRow(
                        TikumIcons.tag,
                        Text(category?.name ?? 'Any category', style: style),
                      ),
                    if (_query.hasSlots)
                      TikumMetaRow(
                        TikumIcons.users,
                        Text('Open spots', style: style),
                      ),
                  ],
                ),
              ),
              RotatedBox(
                quarterTurns: _more ? 2 : 0,
                child: TikumIcon(
                  TikumIcons.chevronDown,
                  size: 20,
                  color: context.colors.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Scrolls to the Start and End fields: they unfold under the buttons on
  /// most phones.
  void _showHours() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final fields = _hoursKey.currentContext;
      if (fields == null) return;
      Scrollable.ensureVisible(
        fields,
        duration: TikumMotion.of(context, TikumMotion.medium),
        curve: TikumMotion.enter,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  Widget _timeSection() {
    final from = _query.timeFrom, to = _query.timeTo;
    void select(String? start, String? end) {
      _custom = false;
      _update(_query.copyWith(timeFrom: start, timeTo: end));
    }

    return _section(
      'Time',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: TikumSpace.sm,
        children: [
          if (widget.only == null) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                TikumChip(
                  label: 'Any time',
                  selected: _timeName == 'Any time',
                  onTap: () => select(null, null),
                ),
                for (final (name, start, end) in timeGroups)
                  TikumChip(
                    label: name,
                    selected: _timeName == name,
                    onTap: () => select(start, end),
                  ),
                TikumChip(
                  label: 'Custom',
                  selected: _timeName == 'Custom',
                  onTap: () {
                    setState(() => _custom = true);
                    _showHours();
                  },
                ),
              ],
            ),
            Text(
              switch ((from, to)) {
                (null, null) => 'Any time',
                (final from?, null) => 'From $from',
                (null, final to?) => 'Until $to',
                (final from?, final to?) => 'Between $from and $to',
              },
              style: TikumText.body13.copyWith(color: context.colors.inkMuted),
            ),
          ],
          if (widget.only != null || _timeName == 'Custom')
            Row(
              key: _hoursKey,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Expanded(child: _timeField(start: true)),
                Expanded(child: _timeField(start: false)),
              ],
            ),
        ],
      ),
    );
  }

  /// One end of the range: a tap picks it, the clear button opens it again.
  Widget _timeField({required bool start}) {
    final label = start ? 'Start' : 'End';
    final value = start ? _query.timeFrom : _query.timeTo;
    return TikumTextField(
      label: label,
      controller: start ? _start : _end,
      errorText: start ? null : _timeError,
      readOnly: true,
      trailingIcon: TikumIcons.clock,
      trailing: value == null
          ? null
          : _ClearButton(
              label: 'Clear ${label.toLowerCase()}',
              onTap: () => _setTime(start: start, null),
            ),
      onTap: () => _pickTime(start: start),
    );
  }

  Widget _distanceSection() {
    final km = _query.maxDistanceKm?.round();
    final muted = TikumText.body13.copyWith(color: context.colors.inkMuted);
    // Where a drag inwards is Android's back gesture, past the page margin.
    final back = MediaQuery.systemGestureInsetsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: TikumSpace.sm,
      children: [
        Text(
          km == null ? 'Any distance' : 'Within $km km of you',
          style: TikumText.body14SemiBold,
        ),
        Padding(
          padding: EdgeInsets.only(
            left: max(0, back.left - TikumSpace.page),
            right: max(0, back.right - TikumSpace.page),
          ),
          child: TikumDistanceSlider(
            valueKm: km ?? _anyDistanceKm,
            onChanged: (value) => _update(
              _query.copyWith(
                maxDistanceKm: value >= _anyDistanceKm
                    ? null
                    : value.toDouble(),
              ),
            ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(child: Text('Under 1 km', style: muted)),
            Flexible(
              child: Text('Over 20 km', style: muted, textAlign: TextAlign.end),
            ),
          ],
        ),
      ],
    );
  }

  Widget _areaSection() {
    return _section(
      'Area',
      TikumTextField(
        controller: _area,
        readOnly: true,
        leadingIcon: TikumIcons.pin,
        onTap: _pickArea,
      ),
    );
  }

  /// Free and "Rp200k+" chips, then two thumbs from Rp1k to Rp200k in
  /// [_feeStep]s for a paid range. A chip and the slider replace each
  /// other; the slider's whole width is any fee.
  Widget _feeSection() {
    final colors = context.colors;
    final muted = TikumText.body13.copyWith(color: colors.inkMuted);
    final label = feeLabel(_query);
    final free = _query.feeMin == null && _query.feeMax == 0;
    final over = _query.feeMin == _feeCeiling && _query.feeMax == null;
    // Under a chip the slider rests at its whole width, dimmed.
    // RangeSlider asserts min <= start <= end <= max.
    final low = free || over
        ? _feeFloor
        : (_query.feeMin ?? _feeFloor).clamp(_feeFloor, _feeCeiling);
    final high = free || over
        ? _feeCeiling
        : (_query.feeMax ?? _feeCeiling).clamp(low, _feeCeiling);
    SessionQuery withFee(int? min, int? max) =>
        _query.copyWith(feeMin: min, feeMax: max);
    return _section(
      'Fee range',
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: TikumSpace.sm,
        children: [
          Wrap(
            spacing: 8,
            children: [
              TikumChip(
                label: 'Free',
                selected: free,
                onTap: () =>
                    _update(free ? withFee(null, null) : withFee(null, 0)),
              ),
              TikumChip(
                label: '${formatRupiahShort(_feeCeiling)}+',
                selected: over,
                onTap: () => _update(
                  over ? withFee(null, null) : withFee(_feeCeiling, null),
                ),
              ),
            ],
          ),
          Text(switch (label) {
            null => 'Any fee',
            'Free' => 'Free',
            _ => '$label per person',
          }, style: TikumText.body14SemiBold),
          Semantics(
            label: 'Fee range',
            // No tick marks: 199 steps read as a dotted line, unlike the
            // distance slider.
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                rangeTickMarkShape: const RoundRangeSliderTickMarkShape(
                  tickMarkRadius: 0,
                ),
              ),
              child: RangeSlider(
                values: RangeValues(low.toDouble(), high.toDouble()),
                min: _feeFloor.toDouble(),
                max: _feeCeiling.toDouble(),
                divisions: (_feeCeiling - _feeFloor) ~/ _feeStep,
                activeColor: free || over ? colors.inkSubtle : colors.ink,
                inactiveColor: colors.borderStrong,
                semanticFormatterCallback: (value) =>
                    formatRupiahShort(value.round()),
                onChanged: (values) {
                  final min = values.start.round();
                  final max = values.end.round();
                  _update(
                    min <= _feeFloor && max >= _feeCeiling
                        ? withFee(null, null)
                        : withFee(min, max),
                  );
                },
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(formatRupiahShort(_feeFloor), style: muted),
              Text(formatRupiahShort(_feeCeiling), style: muted),
            ],
          ),
        ],
      ),
    );
  }

  Widget _slotsSection() {
    return _section(
      'Spots available',
      Row(
        children: [
          const Expanded(
            child: Text(
              'Only sessions with open spots',
              style: TikumText.body14Medium,
            ),
          ),
          TikumToggle(
            value: _query.hasSlots,
            semanticLabel: 'Only sessions with open spots',
            onChanged: (value) => _update(_query.copyWith(hasSlots: value)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The area name shows once the districts have loaded.
    ref.listen(districtsProvider, (previous, next) => _syncFields());
    // No result count: it would need a request on every filter change
    // (app-structure.md § Discover).
    const showLabel = 'Show sessions';

    final media = MediaQuery.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: media.size.height * 0.9),
      child: Material(
        color: context.colors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: TikumInsets.horizontal.copyWith(top: TikumSpace.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: TikumSpace.lg,
                children: [
                  const TikumSheetHandle(),
                  Semantics(
                    header: true,
                    child: Text(
                      widget.only?.title ?? 'Filters',
                      style: TikumText.title20,
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: TikumInsets.pageAboveBar.copyWith(
                  top: widget.only == null ? TikumSpace.xl : TikumSpace.lg,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: TikumSpace.xl,
                  children: switch (widget.only) {
                    null => [
                      _dateSection(),
                      _distanceSection(),
                      _feeSection(),
                      _moreFilters(),
                      TikumCollapsible(
                        collapsed: !_more,
                        onEnd: () {
                          if (_more && _timeError != null) _showHours();
                        },
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: TikumSpace.xl,
                          children: [
                            _timeSection(),
                            _areaSection(),
                            if (widget.showCategory) _categorySection(),
                            _slotsSection(),
                          ],
                        ),
                      ),
                    ],
                    FilterSection.time => [_timeSection()],
                    FilterSection.distance => [_distanceSection()],
                    FilterSection.fee => [_feeSection()],
                  },
                ),
              ),
            ),
            Padding(
              padding: TikumInsets.horizontal.copyWith(
                bottom: TikumInsets.bottomGutter(context),
              ),
              child: Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: TikumButton(
                      label: 'Reset',
                      variant: TikumButtonVariant.secondary,
                      onPressed: _reset,
                    ),
                  ),
                  Expanded(
                    child: TikumButton(label: showLabel, onPressed: _apply),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The clear icon at the end of a time field that is set.
class _ClearButton extends StatelessWidget {
  const _ClearButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: Material(
      type: MaterialType.transparency,
      child: InkResponse(
        onTap: onTap,
        radius: 20,
        child: SizedBox.square(
          dimension: 40,
          child: Center(
            child: TikumIcon(
              TikumIcons.clear,
              size: 18,
              color: context.colors.inkMuted,
            ),
          ),
        ),
      ),
    ),
  );
}
