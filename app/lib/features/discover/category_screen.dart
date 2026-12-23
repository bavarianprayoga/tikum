import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart' show SessionSearchResult;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/pull_to_refresh.dart';
import '../../core/widgets/card_grid.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/illustration.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/motion_widgets.dart';
import 'browse_session_card.dart';
import 'discover_screen.dart' show KeepPreviousResults;
import 'filter_bar.dart';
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

  /// The results fade in on the first load only; new filters crossfade.
  final _reveal = FirstLoadReveal();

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
  /// `category_id`), or null until the categories have loaded.
  int? _categoryId() {
    final categories = ref.watch(categoriesProvider);
    if (categories.hasValue) {
      for (final c in categories.requireValue) {
        if (c.slug == widget.slug) return c.id;
      }
    }
    return null;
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
    return TikumPullToRefresh(
      hasContent: result.hasValue,
      onRefresh: () => search != null
          ? ref.refresh(search.future)
          : ref.refresh(categoriesProvider.future),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: TikumInsets.pageAboveBar,
        children: [
          TikumSearchField(
            hint: 'Search in $name',
            controller: _search,
            onSubmitted: _setKeyword,
            onChanged: _onChanged,
            // GET /sessions takes q up to 100 characters (sessions.md).
            maxLength: 100,
          ),
          FilterBar(
            query: _query.copyWith(categoryId: categoryId),
            onChanged: (query) => setState(() => _query = query),
          ),
          KeepPreviousResults(
            // The count and the cards fade themselves in.
            fadeFirst: false,
            queryKey: _query.copyWith(categoryId: categoryId),
            result: result,
            error: (error) => TikumLoadError(
              title: "Couldn't load sessions",
              body: searchErrorBody(error),
              centered: false,
              retrying: (search == null ? categories : result).isLoading,
              onRetry: () => ref.invalidate(search ?? categoriesProvider),
            ),
            data: (data) {
              _reveal.shown();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: TikumSpace.sm,
                children: [
                  FirstLoadFadeIn.wrap(
                    0,
                    reveal: _reveal,
                    child: Text(
                      data.total == 1 ? '1 session' : '${data.total} sessions',
                      style: muted,
                    ),
                  ),
                  if (data.sessions.isEmpty)
                    FirstLoadFadeIn.wrap(
                      1,
                      reveal: _reveal,
                      child: const TikumEmptyState(
                        icon: TikumIcons.search,
                        illustration: TikumIllustration.search,
                        title: 'No sessions found',
                        body: 'Try a wider distance, another date, or fewer filters',
                      ),
                    )
                  else
                    TikumCardGrid(
                      children: [
                        // The count above fades in first.
                        for (final (i, s) in data.sessions.indexed)
                          FirstLoadFadeIn.wrap(
                            i + 1,
                            reveal: _reveal,
                            child: BrowseSessionCard(
                              s,
                              heroTag: sessionHeroTag('category', s.id),
                            ),
                          ),
                      ],
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
