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

/// Whether I have a session before today (Jakarta day): the Past pill only
/// shows when there is something to unfold. False while loading.
final hasPastSessionsProvider = Provider<bool>((ref) {
  final list = ref.watch(mySessionsProvider).value;
  if (list == null) return false;
  final today = jakartaDay(tikumNow());
  return list.any((s) => jakartaDay(s.startTime).isBefore(today));
});

/// Whether a list still owes its first-load fade (#6). Held in the screen's
/// state; [shown] is called from the list's data build, so only children
/// that mount in that frame fade in.
class FirstLoadReveal {
  bool _revealed = false;
  bool _scheduled = false;

  /// True until the frame of the first data build has ended.
  bool get animate => !_revealed;

  /// The list has data on screen: stop fading children in after this frame.
  void shown() {
    if (_revealed || _scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _revealed = true);
  }
}

/// The child at [index] of a list: the first [count] fade in over their
/// skeleton ([TikumHandoff]), 40 ms apart and in place
/// ([TikumStaggeredFadeIn]), when they mount during the list's first data
/// build. Whether to fade is decided once, as the child
/// mounts, so a rebuild mid-fade lets it finish, and a child that mounts
/// later (a refresh, scrolled back into view) shows at once.
class FirstLoadFadeIn extends StatefulWidget {
  const FirstLoadFadeIn._({
    required this.index,
    required this.reveal,
    required this.child,
  });

  static const count = 5;

  /// [child], wrapped when it is one of the first [count].
  static Widget wrap(
    int index, {
    required FirstLoadReveal reveal,
    required Widget child,
  }) => index < count
      ? FirstLoadFadeIn._(index: index, reveal: reveal, child: child)
      : child;

  final int index;
  final FirstLoadReveal reveal;
  final Widget child;

  @override
  State<FirstLoadFadeIn> createState() => _FirstLoadFadeInState();
}

class _FirstLoadFadeInState extends State<FirstLoadFadeIn> {
  late final bool _animate = widget.reveal.animate;

  @override
  Widget build(BuildContext context) => _animate
      ? TikumStaggeredFadeIn(index: widget.index, rise: 0, child: widget.child)
      : widget.child;
}

/// Row status from the session's state and the sample clock.
TikumListStatus listStatusOf(Session s) {
  if (s.isCancelled) return TikumListStatus.cancelled;
  if (s.isRescheduled) return TikumListStatus.rescheduled;
  if (s.isOngoing) return TikumListStatus.ongoing;
  if (s.isEnded) return TikumListStatus.ended;
  return TikumListStatus.upcoming;
}

/// "Cancelled · under minimum" / "Rescheduled to Sun 16 Nov" / "Replaced by
/// a new session".
String? listNoteOf(Session s) {
  if (s.isCancelled) {
    final reason = cancelReasonLabel(s);
    if (reason == null) return 'Cancelled';
    // The host's own text as written; a reserved value's label with a lower
    // case first letter ("removed by Tikum").
    return 'Cancelled · ${reason == s.cancelReason ? reason : reason[0].toLowerCase() + reason.substring(1)}';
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
          curve: TikumMotion.exit,
        );
      }
    }
    if (!mounted || generation != _pastGeneration) return;
    setState(() => _pastVisible = false);
  }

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
    // The device copy stays on screen while the list loads, and when the
    // load fails (offline); another account's list never does.
    final onCopy = ref.read(mySessionsProvider.notifier).showsCopy;

    final content = sessions.when<Widget?>(
      skipLoadingOnReload: onCopy,
      skipError: onCopy,
      loading: () => null,
      error: (error, _) => const Center(
        child: TikumEmptyState(
          icon: TikumIcons.alert,
          title: "Couldn't load your sessions",
          body: 'Try again in a moment.',
        ),
      ),
      data: (list) {
        _reveal.shown();
        final today = jakartaDay(tikumNow());
        final past = <_DayGroup>[];
        final upcoming = <_DayGroup>[];
        for (final s in list) {
          final day = jakartaDay(s.startTime);
          final target = day.isBefore(today) ? past : upcoming;
          if (target.isNotEmpty && target.last.day == day) {
            target.last.sessions.add(s);
          } else {
            target.add(_DayGroup(day, s.startTime, [s]));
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
          return const Center(
            child: TikumEmptyState(
              icon: TikumIcons.sessions,
              illustration: TikumIllustration.sessions,
              title: 'No upcoming sessions',
              body: 'Sessions you join or host show up here.',
            ),
          );
        }

        // Before the centre the list grows upward: its first child sits
        // right above Today. Most recent day first, after the divider.
        final pastChildren = <Widget>[
          if (showPast) ...[
            const Padding(
              padding: EdgeInsets.only(bottom: 14),
              child: TikumDivider(),
            ),
            for (var i = past.length - 1; i >= 0; i--)
              Padding(
                key: i == past.length - 1 ? _recentPastKey : null,
                padding: const EdgeInsets.only(bottom: 22),
                child: _GroupView(past[i]),
              ),
          ],
        ];

        // Pull to refresh (architecture.md § Data freshness).
        return TikumPullToRefresh(
          onRefresh: () => ref.refresh(mySessionsProvider.future),
          child: CustomScrollView(
            controller: _controller,
            center: _centerKey,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverList.list(children: pastChildren),
              ),
              SliverPadding(
                key: _centerKey,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                sliver: SliverList.builder(
                  itemCount: upcoming.length,
                  itemBuilder: (context, index) => FirstLoadFadeIn.wrap(
                    index,
                    reveal: _reveal,
                    child: _GroupView(
                      upcoming[index],
                      gap: index > 0,
                      printing: printing,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    return TikumHandoff(
      solid: true,
      fadeChild: false,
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
  const _GroupView(this.group, {this.gap = false, this.printing});
  final bool gap;
  final String? printing;

  final _DayGroup group;

  @override
  Widget build(BuildContext context) {
    final single = group.sessions.length == 1;
    Widget row(Session s) {
      final item = Padding(
        padding: const EdgeInsets.only(top: 10),
        child: SessionRow(s, heroTag: sessionHeroTag('sessions', s.id)),
      );
      return !single && s.id == printing
          ? _PrintTicket(key: ValueKey(s.id), id: s.id, child: item)
          : item;
    }

    final day = Padding(
      padding: EdgeInsets.only(top: gap ? 22 : 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TikumDateHeader(
            title: relativeDayTitle(group.sample),
            date: relativeDaySubtitle(group.sample),
          ),
          for (final s in group.sessions) row(s),
        ],
      ),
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
      locationLine: standalone
          ? '${s.placeName} · ${distanceAreaLabel(s)}'
          : '${s.placeName} · ${s.area.district}',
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
