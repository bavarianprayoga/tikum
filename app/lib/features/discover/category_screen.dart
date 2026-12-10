import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart' show SessionSearchResult;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import 'browse_session_card.dart';
import 'discover_screen.dart' show KeepPreviousResults;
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

  /// The filters; the category is added from [_categoryId].
  late SessionQuery _query = SessionQuery(
    maxDistanceKm: defaultDistanceFor(ref),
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

  /// The id of [CategoryScreen.slug] (GET /sessions filters by
  /// `category_id`), or null until the categories have loaded. [watch]
  /// only in build.
  int? _categoryId({bool watch = true}) {
    final categories = watch
        ? ref.watch(categoriesProvider)
        : ref.read(categoriesProvider);
    if (categories.hasValue) {
      for (final c in categories.requireValue) {
        if (c.slug == widget.slug) return c.id;
      }
    }
    return null;
  }

  Future<void> _openFilters() async {
    final result = await showFilterSheet(
      context,
      initial: _query.copyWith(categoryId: _categoryId(watch: false)),
    );
    if (result == null || !mounted) return;
    setState(() => _query = result);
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
    final hasTime = q.timeFrom != null || q.timeTo != null;
    final hasFee = q.feeMin != null || q.feeMax != null;
    final km = q.maxDistanceKm?.round();
    return [
      (q.date == null ? 'Any date' : dayLabel(q.date!), q.date != null),
      (
        hasTime
            ? '${q.timeFrom ?? '00:00'}–${q.timeTo ?? '23:59'}'
            : 'Any time',
        hasTime,
      ),
      (km == null ? 'Any distance' : 'Within $km km', km != null),
      (
        districtNameIn(ref.watch(districtsProvider).value, q.districtCode) ??
            'Area',
        q.districtCode != null,
      ),
      (
        hasFee
            ? '${formatRupiahShort(q.feeMin ?? 0)}–'
                  '${formatRupiahShort(q.feeMax ?? 200000)}'
            : 'Fee',
        hasFee,
      ),
      ('Slots', q.hasSlots),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final name = _categoryName();
    final categoryId = _categoryId();
    final categories = ref.watch(categoriesProvider);
    // The search waits for the category id.
    final search = categoryId == null
        ? null
        : sessionSearchProvider(_query.copyWith(categoryId: categoryId));
    final result = search != null
        ? ref.watch(search)
        : categories.hasError
        ? AsyncError<SessionSearchResult>(
            categories.error!,
            categories.stackTrace ?? StackTrace.empty,
          )
        : const AsyncLoading<SessionSearchResult>();
    final muted = TikumText.body13.copyWith(color: context.colors.inkMuted);

    // Pull to refresh (architecture.md § Data freshness).
    return RefreshIndicator(
      onRefresh: () => search != null
          ? ref.refresh(search.future)
          : ref.refresh(categoriesProvider.future),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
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
          KeepPreviousResults(
            queryKey: _query.copyWith(categoryId: categoryId),
            result: result,
            error: (error) => TikumEmptyState(
              icon: TikumIcons.alert,
              title: "Couldn't load sessions",
              body: searchErrorBody(error),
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
                    body:
                        'Try a wider distance, another date, or fewer filters.',
                  )
                else
                  for (final s in data.sessions)
                    BrowseSessionCard(
                      s,
                      heroTag: sessionHeroTag('category', s.id),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
