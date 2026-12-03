import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import 'browse_session_card.dart';
import 'filter_sheet.dart';

/// 5b Category (one screen per category; the shell top bar shows its name
/// with a back chevron).
class CategoryScreen extends ConsumerStatefulWidget {
  const CategoryScreen({super.key, required this.slug});

  /// `categories.slug`, e.g. "sports".
  final String slug;

  @override
  ConsumerState<CategoryScreen> createState() => _CategoryScreenState();
}

class _CategoryScreenState extends ConsumerState<CategoryScreen> {
  final _search = TextEditingController();
  late SessionQuery _query = SessionQuery(
    categorySlug: widget.slug,
    maxDistanceKm: defaultDistanceKm.toDouble(),
  );

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _setKeyword(String text) {
    final q = text.trim();
    setState(() => _query = _query.copyWith(q: q.isEmpty ? null : q));
  }

  void _onChanged(String text) {
    if (text.trim().isEmpty && _query.q != null) _setKeyword('');
  }

  Future<void> _openFilters() async {
    final result = await showFilterSheet(context, initial: _query);
    if (result == null || !mounted) return;
    setState(() => _query = result.copyWith(categorySlug: widget.slug));
  }

  String _categoryName() {
    final categories = ref.watch(categoriesProvider);
    if (categories.hasValue) {
      for (final c in categories.requireValue) {
        if (c.slug == widget.slug) return c.name;
      }
    }
    return widget.slug;
  }

  List<(String, bool)> _chips() {
    final q = _query;
    final hasTime = q.startTime != null || q.endTime != null;
    final hasFee = q.minFee != null || q.maxFee != null;
    final km = q.maxDistanceKm?.round();
    return [
      (q.date == null ? 'Any date' : dayLabel(q.date!), q.date != null),
      (
        hasTime
            ? '${q.startTime ?? '00:00'}–${q.endTime ?? '23:59'}'
            : 'Any time',
        hasTime,
      ),
      (km == null ? 'Any distance' : 'Within $km km', km != null),
      (
        areaNameIn(ref.watch(areasNearProvider(null)).value, q.areaId) ??
            'Area',
        q.areaId != null,
      ),
      (
        hasFee
            ? '${formatRupiahShort(q.minFee ?? 0)}–'
                  '${formatRupiahShort(q.maxFee ?? 200000)}'
            : 'Fee',
        hasFee,
      ),
      ('Slots', q.hasSlots),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final name = _categoryName();
    final result = ref.watch(sessionSearchProvider(_query));
    final muted = TikumText.body13.copyWith(color: context.colors.inkMuted);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        TikumSearchField(
          hint: 'Search in $name',
          controller: _search,
          onSubmitted: _setKeyword,
          onChanged: _onChanged,
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: 8,
            children: [
              for (final (label, selected) in _chips())
                TikumChip(
                  label: label,
                  selected: selected,
                  onTap: _openFilters,
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        result.when(
          loading: () => const BrowseLoading(),
          error: (error, _) => const TikumEmptyState(
            icon: TikumIcons.alert,
            title: "Couldn't load sessions",
            body: 'Try again in a moment.',
          ),
          data: (data) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Text(
                data.total == 1 ? '1 session' : '${data.total} sessions',
                style: muted,
              ),
              if (data.sessions.isEmpty)
                const TikumEmptyState(
                  icon: TikumIcons.search,
                  title: 'No sessions found',
                  body: 'Try a wider distance, another date, or fewer filters.',
                )
              else
                for (final s in data.sessions) BrowseSessionCard(s),
            ],
          ),
        ),
      ],
    );
  }
}
