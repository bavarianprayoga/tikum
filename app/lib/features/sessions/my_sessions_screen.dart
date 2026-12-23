import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/clock.dart';
import '../../core/format.dart';
import '../../core/models/session.dart';
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/pull_to_refresh.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/illustration.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/rows.dart';
import '../../core/widgets/ticket.dart';
import '../discover/browse_session_card.dart';

/// Kept across shell branches until the created ticket gets its first turn.
class NewSession extends Notifier<String?> {
  @override
  String? build() => null;
  void remember(String id) => state = id;
  void forget(String id) {
    if (state == id) state = null;
  }
}

final newSessionProvider = NotifierProvider<NewSession, String?>(
  NewSession.new,
);

/// Whether the Sessions tab shows past groups above Today (the "Past" pill).
class ShowPastNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;
}

final showPastProvider = NotifierProvider<ShowPastNotifier, bool>(
  ShowPastNotifier.new,
);

/// The moment whose day [s] is listed under: its start, or now while it
/// runs, so one that started yesterday evening isn't a past session yet.
DateTime _listedAt(Session s) => s.isOngoing ? tikumNow() : s.startTime;

/// Whether I have a session before today (Jakarta day): the Past pill only
/// shows when there is something to unfold. False while loading.
final hasPastSessionsProvider = Provider<bool>((ref) {
  final list = ref.watch(mySessionsProvider).value;
  if (list == null) return false;
  final today = jakartaDay(tikumNow());
  return list.any((s) => jakartaDay(_listedAt(s)).isBefore(today));
});

/// Row status from the session's state and the sample clock.
TikumListStatus listStatusOf(Session s) {
  if (s.isCancelled) return TikumListStatus.cancelled;
  if (s.isRescheduled) return TikumListStatus.rescheduled;
  if (s.isOngoing) return TikumListStatus.ongoing;
  if (s.isEnded) return TikumListStatus.ended;
  return TikumListStatus.upcoming;
}

/// "Cancelled, too few people joined" / "Rescheduled to Sun 16 Nov" / "Replaced by
/// a new session".
String? listNoteOf(Session s) {
  if (s.isCancelled) {
    final reason = cancelReasonLabel(s);
    if (reason == null) return 'Cancelled';
    // The host's own text as written; a reserved value's label with a lower
    // case first letter ("removed by Tikum").
    return 'Cancelled, ${reason == s.cancelReason ? reason : reason[0].toLowerCase() + reason.substring(1)}';
  }
  if (s.isRescheduled) return rescheduledLabel(s);
  return null;
}

/// 8a / 8b / 8c Sessions tab: my joined and hosted sessions grouped by
/// Jakarta day.
///
/// The list is centred on the first upcoming day (Today), so turning Past
/// on builds the past days upward above it without moving Today, then
/// scrolls up just enough to show the most recent past day. Turning it off
/// scrolls back to Today before the past days go.
class MySessionsScreen extends ConsumerStatefulWidget {
  const MySessionsScreen({super.key});

  @override
  ConsumerState<MySessionsScreen> createState() => _MySessionsScreenState();
}

class _MySessionsScreenState extends ConsumerState<MySessionsScreen> {
  String? _offered;
  final _controller = ScrollController();
  final _centerKey = GlobalKey(debugLabel: 'sessions-center');
  final _recentPastKey = GlobalKey(debugLabel: 'sessions-recent-past');

  /// Past days are built (also while scrolling back to Today after the
  /// pill was turned off).
  late bool _pastVisible = ref.read(showPastProvider);

  /// Bumped on every toggle, so a stale scroll's end changes nothing.
  var _pastGeneration = 0;

  /// The upcoming days fade in on the first load only.
  final _reveal = FirstLoadReveal();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _pastChanged(bool on) {
    final generation = ++_pastGeneration;
    if (on) {
      setState(() => _pastVisible = true);
      // After the past days are laid out above Today.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || generation != _pastGeneration) return;
        final target = _recentPastKey.currentContext;
        if (target == null) return;
        Scrollable.ensureVisible(
          target,
          duration: TikumMotion.of(context, TikumMotion.medium),
          curve: TikumMotion.enter,
        );
      });
    } else {
      _hidePast(generation);
    }
  }

  Future<void> _hidePast(int generation) async {
    if (_controller.hasClients && _controller.position.pixels < 0) {
      final duration = TikumMotion.exitOf(context, TikumMotion.medium);
      if (duration == Duration.zero) {
        _controller.jumpTo(0);
      } else {
        await _controller.animateTo(
          0,
          duration: duration,
          curve: TikumMotion.standard,
        );
      }
    }
    if (!mounted || generation != _pastGeneration) return;
    setState(() => _pastVisible = false);
  }

  /// Pull to refresh (architecture.md § Data freshness).
  Widget _refreshable(Widget list, {bool hasContent = true}) =>
      TikumPullToRefresh(
        hasContent: hasContent,
        onRefresh: () => ref.refresh(mySessionsProvider.future),
        child: list,
      );

  /// The empty or error state: in the middle, or scrolling where it doesn't
  /// fit, and pulled to refresh like the list.
  Widget _message(Widget message) => _refreshable(
    hasContent: message is! TikumLoadError,
    CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(child: message),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(showPastProvider, (previous, next) {
      if (previous != next) _pastChanged(next);
    });
    final sessions = ref.watch(mySessionsProvider);
    final pending = ref.watch(newSessionProvider);
    final visible = TickerMode.valuesOf(context).enabled;
    final reduced = TikumMotion.reduced(context);
    final offered = _offered;
    void forget(String id) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(newSessionProvider.notifier).forget(id);
      });
    }

    if (!visible && offered != null) {
      forget(offered);
      _offered = null;
    }
    if (pending == null) _offered = null;
    // The list stays on screen while it loads again, and when that fails
    // (offline).
    final content = sessions.when<Widget?>(
      skipLoadingOnReload: sessions.hasValue,
      skipError: true,
      loading: () => null,
      error: (error, _) => _message(
        TikumLoadError(
          title: "Couldn't load your sessions",
          body: 'Try again in a moment',
          retrying: sessions.isLoading,
          onRetry: () => ref.invalidate(mySessionsProvider),
          centered: false,
        ),
      ),
      data: (list) {
        _reveal.shown();
        final today = jakartaDay(tikumNow());
        final past = <_DayGroup>[];
        final upcoming = <_DayGroup>[];
        for (final s in list) {
          final at = _listedAt(s);
          final day = jakartaDay(at);
          final target = day.isBefore(today) ? past : upcoming;
          if (target.isNotEmpty && target.last.day == day) {
            target.last.sessions.add(s);
          } else {
            target.add(_DayGroup(day, at, [s]));
          }
        }
        if (visible &&
            pending != null &&
            upcoming.any((g) => g.sessions.any((s) => s.id == pending))) {
          if (reduced) {
            forget(pending);
          } else {
            _offered = pending;
          }
        }
        final printing = visible && !reduced && pending == _offered
            ? pending
            : null;
        final showPast = _pastVisible && past.isNotEmpty;

        if (upcoming.isEmpty && !showPast) {
          return _message(
            const TikumEmptyState(
              icon: TikumIcons.sessions,
              illustration: TikumIllustration.sessions,
              title: 'No upcoming sessions',
              body: 'Sessions you join or host show up here',
            ),
          );
        }

        // Before the centre the list grows upward: its first child sits
        // right above Today. Most recent day first, after the divider.
        final pastChildren = <Widget>[
          if (showPast) ...[
            const Padding(
              padding: EdgeInsets.only(top: TikumSpace.xl),
              child: TikumDivider(),
            ),
            for (var i = past.length - 1; i >= 0; i--)
              _GroupView(
                past[i],
                key: i == past.length - 1 ? _recentPastKey : null,
              ),
          ],
        ];

        return _refreshable(
          CustomScrollView(
            key: const PageStorageKey('my-sessions'),
            controller: _controller,
            center: _centerKey,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: TikumInsets.horizontal,
                sliver: SliverList.list(children: pastChildren),
              ),
              SliverPadding(
                key: _centerKey,
                padding: TikumInsets.pageAboveBar.copyWith(top: 0),
                sliver: SliverList.builder(
                  itemCount: upcoming.length,
                  itemBuilder: (context, index) => FirstLoadFadeIn.wrap(
                    index,
                    reveal: _reveal,
                    child: _GroupView(upcoming[index], printing: printing),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    return TikumHandoff(
      solid: !sessions.hasError,
      fadeChild: sessions.hasError,
      skeleton: const BrowseLoading(layout: BrowseLoadingLayout.rows),
      child: content,
    );
  }
}

class _DayGroup {
  _DayGroup(this.day, this.sample, this.sessions);

  /// Jakarta calendar day (UTC midnight).
  final DateTime day;

  /// A moment on that day, for the labels.
  final DateTime sample;
  final List<Session> sessions;
}

class _GroupView extends StatelessWidget {
  const _GroupView(this.group, {super.key, this.printing});
  final String? printing;

  final _DayGroup group;

  @override
  Widget build(BuildContext context) {
    final single = group.sessions.length == 1;
    Widget row(Session s) {
      final item = SessionRow(s, heroTag: sessionHeroTag('sessions', s.id));
      return !single && s.id == printing
          ? _PrintTicket(key: ValueKey(s.id), id: s.id, child: item)
          : item;
    }

    final day = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TikumDateHeader(
          title: relativeDayTitle(group.sample),
          date: relativeDaySubtitle(group.sample),
        ),
        for (final (i, s) in group.sessions.indexed) ...[
          if (i > 0) const SizedBox(height: TikumSpace.sm),
          row(s),
        ],
      ],
    );
    return single && group.sessions.first.id == printing
        ? _PrintTicket(key: ValueKey(printing), id: printing!, child: day)
        : day;
  }
}

/// Mounting starts the clock, so a lazy day can wait below the fold.
class _PrintTicket extends ConsumerWidget {
  const _PrintTicket({super.key, required this.id, required this.child});
  final String id;
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      TweenAnimationBuilder<double>(
        duration: TikumMotion.signature * 2,
        tween: Tween(begin: 0, end: 1),
        curve: const Interval(.5, 1, curve: TikumMotion.standard),
        onEnd: () => ref.read(newSessionProvider.notifier).forget(id),
        builder: (context, t, child) => ClipRect(
          child: Align(
            alignment: Alignment.bottomCenter,
            heightFactor: t,
            child: child,
          ),
        ),
        child: child,
      );
}

/// A session as a ticket row. [standalone] rows have no day header above
/// them (Home), so an upcoming one shows its day under the time, and the
/// location line shows the distance instead of the category. [withDay]
/// rows sit under a month header (a profile's past sessions), so every one
/// shows its day under the time.
class SessionRow extends StatelessWidget {
  const SessionRow(
    this.session, {
    super.key,
    this.standalone = false,
    this.withDay = false,
    this.heroTag,
  });

  final Session session;
  final bool standalone;
  final bool withDay;

  /// The ticket's [Hero] tag prefix ([sessionHeroTag]); null = no Hero.
  final String? heroTag;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final status = listStatusOf(s);
    return TikumSessionListRow(
      status: status,
      timeLabel: timeLabel(s.startTime),
      untilLabel: switch (status) {
        _ when withDay => dayLabel(s.startTime),
        TikumListStatus.ended => timeRangeLabel(s.startTime, s.endTime),
        TikumListStatus.upcoming when standalone => relativeDayTitle(
          s.startTime,
        ),
        _ => 'to ${timeLabel(s.endTime)}',
      },
      title: s.name,
      isHost: s.isHost,
      category: standalone ? null : s.categoryLabel,
      locationLine: sessionPlaceLabel(s),
      distance: standalone && s.distanceKm != null
          ? distanceLabel(s.distanceKm!)
          : null,
      filled: s.takenCount,
      max: s.maxParticipants,
      reservedLabel: s.reservedSlots > 0 ? '${s.reservedSlots} reserved' : null,
      feeLabel: feeShort(s),
      note: listNoteOf(s),
      imagePath: s.coverImage,
      categoryColor: TikumColors.category(s.category.slug),
      heroTag: heroTag,
      onTap: () => openSession(context, s, heroTag: heroTag),
    );
  }
}
