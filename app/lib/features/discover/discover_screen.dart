import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart' show SessionSearchResult;
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/pull_to_refresh.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/card_grid.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/illustration.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/rows.dart';
import 'browse_session_card.dart';
import 'filter_sheet.dart';

/// 5a Discover (search + categories) and 5d search results.
class DiscoverScreen extends ConsumerStatefulWidget {
  const DiscoverScreen({super.key});

  @override
  ConsumerState<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends ConsumerState<DiscoverScreen>
    implements PopEntry<Object?> {
  final _search = TextEditingController();

  /// Submitted keyword; null = browse categories (5a).
  String? _keyword;

  /// Filters for the keyword search (without q).
  SessionQuery _filters = const SessionQuery();

  /// The categories fade in on their first load; the results on the first
  /// load of each search from the categories (later queries crossfade).
  final _categoriesReveal = FirstLoadReveal();
  var _resultsReveal = FirstLoadReveal();

  /// Back on the results returns to the categories. Held on the tabs' own
  /// route, where a [PopScope] here would hold this tab's: once a page over
  /// the tabs has closed, Android asks the app about Back only for that
  /// route, and would leave the app instead.
  ModalRoute<Object?>? _tabsRoute;

  /// False on the results while this tab is the one in view.
  @override
  final ValueNotifier<bool> canPopNotifier = ValueNotifier(true);

  @override
  void onPopInvoked(bool didPop) => onPopInvokedWithResult(didPop, null);

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (!didPop && !canPopNotifier.value) _browseCategories();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(Navigator.of(context).context);
    if (route == _tabsRoute) return;
    _tabsRoute?.unregisterPopEntry(this);
    _tabsRoute = route?..registerPopEntry(this);
  }

  @override
  void dispose() {
    _tabsRoute?.unregisterPopEntry(this);
    canPopNotifier.dispose();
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
        _resultsReveal = FirstLoadReveal();
      });
    }
  }

  void _browseCategories() {
    _search.clear();
    FocusScope.of(context).unfocus();
    setState(() {
      _keyword = null;
      _filters = const SessionQuery();
      _resultsReveal = FirstLoadReveal();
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
    canPopNotifier.value =
        keyword == null || !TickerMode.valuesOf(context).enabled;
    // Pull to refresh (architecture.md § Data freshness).
    return TikumPullToRefresh(
      hasContent: keyword == null
          ? ref.watch(categoriesProvider).hasValue
          : ref.watch(sessionSearchProvider(query)).hasValue,
      onRefresh: () => keyword == null
          ? ref.refresh(categoriesProvider.future)
          : ref.refresh(sessionSearchProvider(query).future),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: TikumInsets.pageAboveBar,
        children: [
          TikumSearchField(
            controller: _search,
            onSubmitted: _submit,
            onChanged: _onChanged,
            onFilterTap: keyword == null ? null : _openFilters,
            filterCount: filterCount(_filters),
            // GET /sessions takes q up to 100 characters (sessions.md).
            maxLength: 100,
          ),
          SizedBox(height: keyword == null ? TikumSpace.xl : TikumSpace.lg),
          // Categories ↔ results crossfade (#10).
          AnimatedSwitcher(
            duration: TikumMotion.fadeOf(context, TikumMotion.crossFade),
            reverseDuration: TikumMotion.exitOf(context, TikumMotion.crossFade),
            switchInCurve: TikumMotion.fade,
            switchOutCurve: TikumMotion.fadeAway,
            layoutBuilder: _topAlignedLayout,
            child: keyword == null
                ? _CategoryList(
                    key: const ValueKey('categories'),
                    reveal: _categoriesReveal,
                  )
                : _SearchResults(
                    key: const ValueKey('results'),
                    keyword: keyword,
                    query: query,
                    reveal: _resultsReveal,
                    onBrowseCategories: _browseCategories,
                  ),
          ),
        ],
      ),
    );
  }
}

/// [AnimatedSwitcher.layoutBuilder] that keeps both children at the top,
/// so a shorter one doesn't float to the middle while they crossfade. The
/// leaving child's cover Heroes are off: old and new results can show the
/// same session, and two Heroes with one tag break the route change.
Widget _topAlignedLayout(Widget? current, List<Widget> previous) => Stack(
  alignment: Alignment.topCenter,
  children: [
    for (final child in previous)
      HeroMode(key: child.key, enabled: false, child: child),
    if (current != null) HeroMode(key: current.key, child: current),
  ],
);

class _CategoryList extends ConsumerWidget {
  const _CategoryList({super.key, required this.reveal});

  final FirstLoadReveal reveal;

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
        const SizedBox(height: TikumSpace.sm),
        // The device copy stays on screen while they load, and offline.
        TikumHandoff(
          solid: !categories.hasError,
          fadeChild: categories.hasError,
          skeleton: const BrowseLoading(layout: BrowseLoadingLayout.tiles),
          child: categories.when<Widget?>(
            skipLoadingOnReload: true,
            skipError: true,
            loading: () => null,
            error: (error, _) => TikumLoadError(
              title: "Couldn't load categories",
              body: 'Try again in a moment',
              centered: false,
              retrying: categories.isLoading,
              onRetry: () => ref.invalidate(categoriesProvider),
            ),
            data: (list) {
              reveal.shown();
              return TikumCardGrid(
                minColumnWidth: TikumCardGrid.rowWidth,
                spacing: 10,
                children: [
                  for (final (i, c) in list.indexed)
                    FirstLoadFadeIn.wrap(
                      i,
                      reveal: reveal,
                      child: TikumCategoryTile(
                        label: c.name,
                        activities: c.activities ?? '',
                        imagePath: c.imagePath,
                        categoryColor: TikumColors.category(c.slug),
                        onTap: () => context.go('/discover/category/${c.slug}'),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// "N sessions for “q”" + cards, or the empty state.
class _SearchResults extends ConsumerWidget {
  const _SearchResults({
    super.key,
    required this.keyword,
    required this.query,
    required this.reveal,
    required this.onBrowseCategories,
  });

  final String keyword;
  final SessionQuery query;
  final FirstLoadReveal reveal;
  final VoidCallback onBrowseCategories;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final result = ref.watch(sessionSearchProvider(query));
    final muted = TikumText.body13.copyWith(color: context.colors.inkMuted);

    return KeepPreviousResults(
      // The count and the cards fade themselves in.
      fadeFirst: false,
      queryKey: query,
      result: result,
      error: (error) => TikumLoadError(
        title: "Couldn't search sessions",
        body: searchErrorBody(error),
        centered: false,
        retrying: result.isLoading,
        onRetry: () => ref.invalidate(sessionSearchProvider(query)),
      ),
      data: (data) {
        reveal.shown();
        final noun = data.total == 1 ? 'session' : 'sessions';
        final children = <Widget>[
          Text('${data.total} $noun for “$keyword”', style: muted),
          if (data.sessions.isEmpty)
            TikumEmptyState(
              icon: TikumIcons.search,
              illustration: TikumIllustration.search,
              title: 'No sessions found',
              body: 'Try a different word, a wider distance, or another date',
              action: TikumButton(
                label: 'Browse categories',
                variant: TikumButtonVariant.secondary,
                size: TikumButtonSize.medium,
                expand: false,
                onPressed: onBrowseCategories,
              ),
            ),
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: TikumSpace.sm,
          children: [
            for (final (i, child) in children.indexed)
              FirstLoadFadeIn.wrap(i, reveal: reveal, child: child),
            if (data.sessions.isNotEmpty)
              TikumCardGrid(
                children: [
                  // The count above fades in first.
                  for (final (i, s) in data.sessions.indexed)
                    FirstLoadFadeIn.wrap(
                      i + 1,
                      reveal: reveal,
                      child: BrowseSessionCard(
                        s,
                        heroTag: sessionHeroTag('search', s.id),
                      ),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}

/// Shows a session search [result] (5b, 5d). The first load shows
/// [BrowseLoading]; while a new query or new filters load, the results
/// last shown stay at 50% under a 2 px accent progress line, and the new
/// results crossfade in (#28). Reloads and refreshes of the same query keep
/// the results as before (the location arriving reloads the search), also
/// when they fail.
class KeepPreviousResults extends StatefulWidget {
  const KeepPreviousResults({
    super.key,
    required this.queryKey,
    required this.result,
    required this.data,
    required this.error,
    this.fadeFirst = true,
  });

  /// Whether the first results fade in over the skeleton here; false when
  /// [data] fades its own parts in.
  final bool fadeFirst;

  /// The query [result] answers (equal queries are the same results).
  final Object queryKey;
  final AsyncValue<SessionSearchResult> result;
  final Widget Function(SessionSearchResult data) data;
  final Widget Function(Object error) error;

  @override
  State<KeepPreviousResults> createState() => _KeepPreviousResultsState();
}

class _KeepPreviousResultsState extends State<KeepPreviousResults> {
  /// The results last shown and the query they answer; null after an error.
  Widget? _shown;
  Object? _shownKey;

  Widget _buildData(SessionSearchResult data) {
    final built = widget.data(data);
    _shown = built;
    _shownKey = widget.queryKey;
    return _DimmedResults(
      key: ValueKey<Object>(widget.queryKey),
      stale: false,
      child: built,
    );
  }

  Widget _buildError(Object error) {
    _shown = null;
    _shownKey = null;
    return KeyedSubtree(
      key: const ValueKey('error'),
      child: widget.error(error),
    );
  }

  @override
  Widget build(BuildContext context) {
    final result = widget.result;
    final Widget? child;
    if (result.isLoading && !result.hasValue && !result.hasError) {
      // A new query: keep the old results (same key, so no crossfade yet).
      final shown = _shown;
      child = shown == null
          ? null
          : _DimmedResults(
              key: ValueKey<Object>(_shownKey!),
              stale: true,
              child: shown,
            );
    } else {
      child = result.when<Widget?>(
        skipLoadingOnReload: true,
        skipError: true,
        loading: () => null,
        error: (error, _) => _buildError(error),
        data: _buildData,
      );
    }
    return TikumHandoff(
      solid: !result.hasError,
      fadeChild: widget.fadeFirst || result.hasError,
      skeleton: const BrowseLoading(layout: BrowseLoadingLayout.results),
      child: child == null
          ? null
          : AnimatedSwitcher(
              duration: TikumMotion.fadeOf(context, TikumMotion.medium),
              reverseDuration: TikumMotion.exitOf(context, TikumMotion.medium),
              switchInCurve: TikumMotion.fade,
              switchOutCurve: TikumMotion.fadeAway,
              layoutBuilder: _topAlignedLayout,
              child: child,
            ),
    );
  }
}

/// [child] at 50% under a 2 px progress line while [stale].
class _DimmedResults extends StatelessWidget {
  const _DimmedResults({super.key, required this.stale, required this.child});

  final bool stale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        AnimatedOpacity(
          opacity: stale ? 0.5 : 1,
          duration: TikumMotion.fadeOf(context, TikumMotion.short),
          curve: TikumMotion.standard,
          child: child,
        ),
        if (stale)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(
              minHeight: 2,
              color: context.colors.accent,
              backgroundColor: Color(0x00000000),
              semanticsLabel: 'Loading sessions',
            ),
          ),
      ],
    );
  }
}
