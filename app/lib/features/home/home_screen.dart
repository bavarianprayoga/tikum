import 'dart:async' show Timer;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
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
import '../chats/chat_navigation.dart';
import '../discover/browse_session_card.dart';
import '../sessions/my_sessions_screen.dart';

const _radius14 = BorderRadius.all(Radius.circular(14));

/// 4a Home (interests set) / 4b Home (no interests: banner + popular near you).
/// Your tickets and the category stubs lead, so Home has something to show
/// before the user has friends or joined sessions.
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

  @override
  Widget build(BuildContext context) {
    final feed = ref.watch(homeFeedProvider);
    final ticketsAsync = ref.watch(yourTicketsProvider);
    final categoriesAsync = ref.watch(categoriesProvider);
    final tickets = ticketsAsync.value;
    final categories = categoriesAsync.value;
    final meAsync = ref.watch(meProvider);
    final Me? me = meAsync.hasValue ? meAsync.requireValue : null;
    final nearDevice = ref.watch(currentLocationProvider) != null;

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
        // Popular near you goes last, under the sections about the user's
        // interests and people.
        final sections = [
          for (final s in data.sections)
            if (s.key != 'popular_nearby') s,
          ?data.section('popular_nearby'),
        ];
        final children = <Widget>[
          if (data.happeningNow case final now?) _HappeningNow(now),
          if (tickets != null)
            _YourTickets(
              [
                for (final s in tickets)
                  if (s.id != data.happeningNow?.id) s,
              ].take(2).toList(),
            ),
          if (categories != null && categories.isNotEmpty)
            _CategoryStubs(categories),
          if (!hasInterests)
            const Padding(
              padding: EdgeInsets.only(top: TikumSpace.xl),
              child: _InterestsBanner(),
            ),
          for (final section in sections)
            if (section.sessions.isNotEmpty)
              _HomeSectionView(
                section,
                homeDistrict: me?.homeDistrict?.name,
                nearDevice: nearDevice,
              )
            else if (section.key == 'friends' && me?.friendsCount == 0)
              const _FindFriends(),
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

class _HappeningNow extends ConsumerWidget {
  const _HappeningNow(this.session);

  final Session session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = session;
    final heroTag = sessionHeroTag('home-now', s.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const TikumSectionHeader('Happening now'),
        TikumHeroTicket(
          categoryName: s.categoryLabel,
          categoryColor: TikumColors.category(s.category.slug),
          whenLabel: 'Happening now, until ${timeLabel(s.endTime)}',
          title: s.name,
          imagePath: s.coverImage,
          locationLine: sessionPlaceLabel(s),
          distance: s.distanceKm == null ? null : distanceLabel(s.distanceKm!),
          feeLabel: feeLine(s),
          filled: s.takenCount,
          max: s.maxParticipants,
          hostLabel: hostedByLabel(s),
          actionLabel: 'Open chat',
          onAction: () => openSessionChat(context, ref, s.id),
          heroTag: heroTag,
          onTap: () => openSession(context, s, heroTag: heroTag),
        ),
      ],
    );
  }
}

/// My next sessions as ticket rows, or a blank ticket before there are any.
class _YourTickets extends StatelessWidget {
  const _YourTickets(this.sessions);

  final List<Session> sessions;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const TikumSectionHeader('Your tickets'),
        if (sessions.isEmpty)
          const _BlankTicket()
        else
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

/// A ticket row with nothing on it yet: a muted stub, the tear line and a way
/// to Discover. Laid out like TikumSessionListRow.
class _BlankTicket extends StatelessWidget {
  const _BlankTicket();

  static const double _stubWidth = 84;
  static const double _perforation = 14;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Material(
      color: colors.surface,
      borderRadius: _radius14,
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              _stubWidth + _perforation + 4,
              14,
              12,
              14,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('No tickets yet', style: TikumText.title16),
                const SizedBox(height: 4),
                Text(
                  'Sessions you join or host show up here',
                  style: TikumText.body12.copyWith(color: colors.inkMuted),
                ),
                const SizedBox(height: 10),
                TikumButton(
                  label: 'Find sessions',
                  size: TikumButtonSize.small,
                  expand: false,
                  onPressed: () => context.go('/discover'),
                ),
              ],
            ),
          ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: _stubWidth,
            child: ColoredBox(
              color: colors.surfaceMuted,
              child: Center(
                child: TikumIcon(
                  TikumIcons.ticket,
                  size: 28,
                  color: colors.inkMuted,
                ),
              ),
            ),
          ),
          const Positioned(
            left: _stubWidth,
            top: 0,
            bottom: 0,
            width: _perforation,
            child: TikumPerforation(vertical: true),
          ),
        ],
      ),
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
        const TikumSectionHeader('Browse by category'),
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

/// 4b Accent banner asking for interests.
class _InterestsBanner extends StatelessWidget {
  const _InterestsBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(TikumSpace.lg),
      decoration: BoxDecoration(
        color: context.colors.accent,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: TikumSpace.sm,
        children: [
          Text(
            'Suggested sessions',
            style: TikumText.body15SemiBold.copyWith(
              color: context.colors.onAccent,
            ),
          ),
          Text(
            'Choose your interests to see suggestions here',
            style: TikumText.body13.copyWith(color: context.colors.onAccent),
          ),
          TikumButton(
            label: 'Choose interests',
            size: TikumButtonSize.small,
            expand: false,
            onPressed: () => context.push('/onboarding'),
          ),
        ],
      ),
    );
  }
}

/// In place of an empty Friends' sessions while the user has no friends.
class _FindFriends extends StatelessWidget {
  const _FindFriends();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const TikumSectionHeader("Friends' sessions"),
        Material(
          color: colors.surface,
          borderRadius: _radius14,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            child: Row(
              spacing: 12,
              children: [
                TikumIcon(
                  TikumIcons.userPlus,
                  size: 24,
                  color: colors.inkMuted,
                ),
                Expanded(
                  child: Text(
                    'Add friends to see the sessions they join',
                    style: TikumText.body13.copyWith(color: colors.inkMuted),
                  ),
                ),
                TikumButton(
                  label: 'Find friends',
                  variant: TikumButtonVariant.secondary,
                  size: TikumButtonSize.small,
                  expand: false,
                  onPressed: () => context.push('/friends/add'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _HomeSectionView extends StatelessWidget {
  const _HomeSectionView(
    this.section, {
    this.homeDistrict,
    this.nearDevice = false,
  });

  final HomeSection section;

  /// The caller's home district name, for "Sessions near …".
  final String? homeDistrict;

  /// The device's location is known, so the feed is measured from it.
  final bool nearDevice;

  /// Popular near you is a list of ticket rows, the others carousels.
  static const _rowsSection = 'popular_nearby';
  static const _maxRows = 5;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TikumSectionHeader(
          section.title,
          subtitle: section.subtitle(
            homeDistrict: homeDistrict,
            nearDevice: nearDevice,
          ),
        ),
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
