import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/rows.dart';
import 'browse_session_card.dart';
import 'filter_sheet.dart';

/// 5a Discover (search + categories) and 5d search results.
class DiscoverScreen extends ConsumerStatefulWidget {
  const DiscoverScreen({super.key});

  @override
  ConsumerState<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends ConsumerState<DiscoverScreen> {
  final _search = TextEditingController();

  /// Submitted keyword; null = browse categories (5a).
  String? _keyword;

  /// Filters for the keyword search (without q).
  SessionQuery _filters = const SessionQuery();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _submit(String text) {
    final q = text.trim();
    if (q.isEmpty) return _onChanged(q);
    setState(() => _keyword = q);
  }

  /// Clearing the keyword goes back to the categories, where nothing shows
  /// the filters: they go too, so the next search starts without them.
  void _onChanged(String text) {
    if (text.trim().isEmpty && _keyword != null) {
      setState(() {
        _keyword = null;
        _filters = const SessionQuery();
      });
    }
  }

  void _browseCategories() {
    _search.clear();
    FocusScope.of(context).unfocus();
    setState(() {
      _keyword = null;
      _filters = const SessionQuery();
    });
  }

  Future<void> _openFilters() async {
    final result = await showFilterSheet(
      context,
      initial: _filters.copyWith(q: _keyword),
      showCategory: true,
    );
    if (result == null || !mounted) return;
    setState(() => _filters = result.copyWith(q: null));
  }

  @override
  Widget build(BuildContext context) {
    final keyword = _keyword;
    final query = _filters.copyWith(q: keyword);
    // Pull to refresh (architecture.md § Data freshness).
    return RefreshIndicator(
      onRefresh: () => keyword == null
          ? ref.refresh(categoriesProvider.future)
          : ref.refresh(sessionSearchProvider(query).future),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          TikumSearchField(
            controller: _search,
            onSubmitted: _submit,
            onChanged: _onChanged,
            onFilterTap: keyword == null ? null : _openFilters,
          ),
          const SizedBox(height: 16),
          if (keyword == null)
            const _CategoryList()
          else
            _SearchResults(
              keyword: keyword,
              query: query,
              onBrowseCategories: _browseCategories,
            ),
        ],
      ),
    );
  }
}

class _CategoryList extends ConsumerWidget {
  const _CategoryList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categories = ref.watch(categoriesProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text('Browse categories', style: TikumText.title18),
        ),
        const SizedBox(height: 16),
        categories.when(
          loading: () => const BrowseLoading(layout: BrowseLoadingLayout.tiles),
          error: (error, _) => const TikumEmptyState(
            icon: TikumIcons.alert,
            title: "Couldn't load categories",
            body: 'Try again in a moment.',
          ),
          data: (list) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              for (final c in list)
                TikumCategoryTile(
                  label: c.name,
                  activities: c.activities ?? '',
                  imagePath: c.imagePath,
                  categoryColor: TikumColors.category(c.slug),
                  onTap: () => context.go('/discover/category/${c.slug}'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// "N sessions for “q”" + cards, or the empty state.
class _SearchResults extends ConsumerWidget {
  const _SearchResults({
    required this.keyword,
    required this.query,
    required this.onBrowseCategories,
  });

  final String keyword;
  final SessionQuery query;
  final VoidCallback onBrowseCategories;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final result = ref.watch(sessionSearchProvider(query));
    final muted = TikumText.body13.copyWith(color: context.colors.inkMuted);

    return result.when(
      // Reloads when the location arrives: keep the results meanwhile.
      skipLoadingOnReload: true,
      loading: () => const BrowseLoading(),
      error: (error, _) => TikumEmptyState(
        icon: TikumIcons.alert,
        title: "Couldn't search",
        body: searchErrorBody(error),
      ),
      data: (data) {
        final noun = data.total == 1 ? 'session' : 'sessions';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text('${data.total} $noun for “$keyword”', style: muted),
            if (data.sessions.isEmpty)
              TikumEmptyState(
                icon: TikumIcons.search,
                title: 'No sessions found',
                body:
                    'Try a different word, a wider distance, or another date.',
                action: TikumButton(
                  label: 'Browse categories',
                  variant: TikumButtonVariant.secondary,
                  size: TikumButtonSize.medium,
                  expand: false,
                  onPressed: onBrowseCategories,
                ),
              )
            else
              for (final s in data.sessions) BrowseSessionCard(s),
          ],
        );
      },
    );
  }
}
