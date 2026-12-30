import 'dart:async' show Timer;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/pull_to_refresh.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/card_grid.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/image.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/ticket.dart';
import '../discover/browse_session_card.dart';
import '../sessions/my_sessions_screen.dart';

const _radius14 = BorderRadius.all(Radius.circular(14));

/// 4a Home: the same sections in the same order for everyone (app-structure.md
/// § Home). A section without sessions is hidden, but my tickets, my interests
/// and my friends show a [_SetupCard] until I have some (4b).
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  /// The list fades in on the first load only.
  final _reveal = FirstLoadReveal();

  /// How long a loaded feed waits for the tickets and the categories, which
  /// would push it down when they come after it.
  static const _wait = Duration(seconds: 1);

  /// Runs once, from the feed's arrival; the page shows when it ends.
  Timer? _waiting;

  @override
  void initState() {
    super.initState();
    // The first open in an app run reads the location once, without asking
    // for the permission (onboarding's Location step asks). The feed waits
    // for the last known position only: a fix reloads it when it arrives.
    ref.read(currentLocationProvider.notifier).locate();
  }

  @override
  void dispose() {
    _waiting?.cancel();
    super.dispose();
  }

  /// Whether the feed's first page still waits for one of [others].
  bool _waitFor(List<AsyncValue<Object?>> others) {
    if (!_reveal.animate || !others.any((o) => o.isLoading && !o.hasValue)) {
      _waiting?.cancel();
      return false;
    }
    _waiting ??= Timer(_wait, () => setState(() {}));
    return _waiting!.isActive;
  }

  /// Loads all of Home again; the categories, which hardly change, only when
  /// they're missing.
  Future<void> _reload() => Future.wait([
    ref.refresh(homeFeedProvider.future),
    ref.refresh(yourTicketsProvider.future),
    if (!ref.read(categoriesProvider).hasValue)
      ref.refresh(categoriesProvider.future),
  ]);

  /// The section [key] of [feed], or nothing while it has no sessions.
  Iterable<Widget> _section(HomeFeed feed, String key) => [
    if (feed.section(key) case final section? when section.sessions.isNotEmpty)
      _HomeSectionView(section),
  ];

  @override
  Widget build(BuildContext context) {
    final feed = ref.watch(homeFeedProvider);
    final ticketsAsync = ref.watch(yourTicketsProvider);
    final categoriesAsync = ref.watch(categoriesProvider);
    final tickets = ticketsAsync.value;
    final categories = categoriesAsync.value;
    final meAsync = ref.watch(meProvider);
    final Me? me = meAsync.hasValue ? meAsync.requireValue : null;

    // The feed reloads when a location fix arrives, and the device copy
    // shows while the API's loads: keep the old one on screen meanwhile,
    // also when the load fails (offline).
    final content = feed.when<Widget?>(
      skipLoadingOnReload: feed.hasValue,
      skipError: true,
      loading: () => null,
      error: (error, _) => TikumLoadError(
        title: "Couldn't load Home",
        body: 'Try again in a moment',
        retrying: feed.isLoading,
        onRetry: () => _reload().ignore(),
      ),
      data: (data) {
        if (_waitFor([ticketsAsync, categoriesAsync])) return null;
        _reveal.shown();
        final hasInterests =
            me?.hasInterests ?? (data.section('recommended') != null);
        // The session on now leads, also one that began before midnight,
        // which the upcoming ones leave out. The device copy can hold one
        // that has ended since.
        final now = (data.happeningNow?.isOngoing ?? false)
            ? data.happeningNow
            : null;
        final children = <Widget>[
          if (now != null || tickets != null)
            _YourTickets(
              [
                ?now,
                for (final s in tickets ?? const <Session>[])
                  if (s.id != now?.id) s,
              ].take(2).toList(),
            ),
          if (categories != null && categories.isNotEmpty)
            _CategoryStubs(categories),
          if (hasInterests)
            ..._section(data, 'recommended')
          else
            _SetupCard(
              title: 'Recommended for you',
              icon: TikumIcons.star,
              text: 'Sessions that match your interests show up here',
              button: 'Choose interests',
              onPressed: () => context.push('/onboarding'),
            ),
          if (me?.friendsCount != 0)
            ..._section(data, 'friends')
          else
            _SetupCard(
              title: "Friends' sessions",
              icon: TikumIcons.userPlus,
              text: 'Sessions your friends join show up here',
              button: 'Find friends',
              onPressed: () => context.push('/friends/add'),
            ),
          ..._section(data, 'hosts_joined'),
          ..._section(data, 'popular_nearby'),
        ];
        // Pull to refresh (architecture.md § Data freshness).
        return TikumPullToRefresh(
          onRefresh: _reload,
          child: ListView.builder(
            key: const PageStorageKey('home-feed'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: TikumInsets.pageAboveBar.copyWith(top: 0),
            itemCount: children.length,
            itemBuilder: (context, index) => FirstLoadFadeIn.wrap(
              index,
              reveal: _reveal,
              child: children[index],
            ),
          ),
        );
      },
    );
    return TikumHandoff(
      solid: !feed.hasError,
      fadeChild: feed.hasError,
      skeleton: const BrowseLoading(layout: BrowseLoadingLayout.home),
      child: content,
    );
  }
}

/// My next two sessions as ticket rows, or a card before there are any.
class _YourTickets extends StatelessWidget {
  const _YourTickets(this.sessions);

  final List<Session> sessions;

  static const _title = 'Your tickets';

  @override
  Widget build(BuildContext context) {
    if (sessions.isEmpty) {
      return _SetupCard(
        title: _title,
        icon: TikumIcons.ticket,
        text: 'Sessions you join or host show up here',
        button: 'Find sessions',
        onPressed: () => context.go('/discover'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const TikumSectionHeader(_title),
        TikumCardGrid(
          minColumnWidth: TikumCardGrid.rowWidth,
          fillRow: true,
          children: [
            for (final s in sessions)
              SessionRow(
                s,
                standalone: true,
                heroTag: sessionHeroTag('home-tickets', s.id),
              ),
          ],
        ),
      ],
    );
  }
}

/// One small ticket per category, opening that category in Discover.
class _CategoryStubs extends StatelessWidget {
  const _CategoryStubs(this.categories);

  final List<Category> categories;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const TikumSectionHeader('Browse categories'),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = TikumCarousel.stubWidth(constraints.maxWidth);
            return SingleChildScrollView(
              key: const PageStorageKey('home-categories'),
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              child: Row(
                spacing: TikumCarousel.spacing,
                children: [
                  for (final c in categories)
                    _CategoryStub(
                      c,
                      key: ValueKey('category-stub-${c.slug}'),
                      width: width,
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Category photo over a band of the category colour, the tear line, the
/// name in the stub lettering.
class _CategoryStub extends StatelessWidget {
  const _CategoryStub(this.category, {super.key, required this.width});

  final Category category;
  final double width;

  @override
  Widget build(BuildContext context) {
    final c = category;
    final colors = context.colors;
    final nameStyle = TikumText.tag12.copyWith(
      fontSize: 13,
      letterSpacing: 13 * 0.03,
      color: colors.ink,
    );
    return SizedBox(
      width: width,
      child: Material(
        color: colors.surface,
        borderRadius: _radius14,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.go('/discover/category/${c.slug}'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: TikumCarousel.stubPhotoHeight(width),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    tikumImage(c.imagePath, fit: BoxFit.cover),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 6,
                      child: ColoredBox(color: TikumColors.category(c.slug)),
                    ),
                  ],
                ),
              ),
              const TikumPerforation(),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 10),
                // A long name scales down inside one full line, so every
                // stub is as tall as the others.
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    ExcludeSemantics(child: Text(' ', style: nameStyle)),
                    Positioned.fill(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          c.name.toUpperCase(),
                          maxLines: 1,
                          style: nameStyle,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A section the user fills by doing something first: what it is for, and the
/// button that does it.
class _SetupCard extends StatelessWidget {
  const _SetupCard({
    required this.title,
    required this.icon,
    required this.text,
    required this.button,
    required this.onPressed,
  });

  final String title;
  final TikumIcons icon;
  final String text;
  final String button;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // Beside it, large text would have room for a word a line.
    final buttonBelow = MediaQuery.textScalerOf(context).scale(14) > 14 * 1.2;
    final what = Row(
      spacing: 12,
      children: [
        TikumIcon(icon, size: 24, color: colors.inkMuted),
        Expanded(
          child: Text(
            text,
            style: TikumText.body13.copyWith(color: colors.inkMuted),
          ),
        ),
      ],
    );
    final action = TikumButton(
      label: button,
      variant: TikumButtonVariant.secondary,
      size: TikumButtonSize.small,
      expand: false,
      onPressed: onPressed,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TikumSectionHeader(title),
        Material(
          color: colors.surface,
          borderRadius: _radius14,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            child: buttonBelow
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 12,
                    children: [
                      what,
                      Padding(
                        padding: const EdgeInsets.only(left: 36),
                        child: action,
                      ),
                    ],
                  )
                : Row(
                    spacing: 12,
                    children: [
                      Expanded(child: what),
                      action,
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

class _HomeSectionView extends StatelessWidget {
  const _HomeSectionView(this.section);

  final HomeSection section;

  /// Popular sessions is a list of ticket rows, the others carousels.
  static const _rowsSection = 'popular_nearby';
  static const _maxRows = 5;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TikumSectionHeader(section.title),
        if (section.key == _rowsSection)
          TikumCardGrid(
            minColumnWidth: TikumCardGrid.rowWidth,
            fillRow: true,
            children: [
              for (final s in section.sessions.take(_maxRows))
                SessionRow(
                  s,
                  standalone: true,
                  heroTag: sessionHeroTag('home-${section.key}', s.id),
                ),
            ],
          )
        else
          LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              key: PageStorageKey('home-${section.key}'),
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: TikumCarousel.spacing,
                children: [
                  for (final s in section.sessions)
                    BrowseSessionCard(
                      s,
                      width: TikumCarousel.cardWidth(constraints.maxWidth),
                      heroTag: sessionHeroTag('home-${section.key}', s.id),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
