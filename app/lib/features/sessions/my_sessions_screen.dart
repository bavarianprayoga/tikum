import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/clock.dart';
import '../../core/format.dart';
import '../../core/models/session.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/rows.dart';
import '../../core/widgets/ticket.dart';
import '../discover/browse_session_card.dart';

/// Whether the Sessions tab shows past groups above Today (the "Past" pill).
class ShowPastNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;
}

final showPastProvider = NotifierProvider<ShowPastNotifier, bool>(
  ShowPastNotifier.new,
);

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
    // The host's own text as written; a reserved value's label in lower case.
    return 'Cancelled · ${reason == s.cancelReason ? reason : reason.toLowerCase()}';
  }
  if (s.isRescheduled) return rescheduledLabel(s);
  return null;
}

/// 8a / 8b / 8c Sessions tab: my joined and hosted sessions grouped by
/// Jakarta day.
class MySessionsScreen extends ConsumerWidget {
  const MySessionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(mySessionsProvider);
    final showPast = ref.watch(showPastProvider);

    return sessions.when(
      loading: () => const BrowseLoading(layout: BrowseLoadingLayout.rows),
      error: (error, _) => const Center(
        child: TikumEmptyState(
          icon: TikumIcons.alert,
          title: "Couldn't load your sessions",
          body: 'Try again in a moment.',
        ),
      ),
      data: (list) {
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

        final children = <Widget>[
          if (showPast && past.isNotEmpty) ...[
            for (final g in past) _GroupView(g),
            const TikumDivider(),
          ],
          for (final g in upcoming) _GroupView(g),
        ];

        if (children.isEmpty) {
          return const Center(
            child: TikumEmptyState(
              icon: TikumIcons.sessions,
              title: 'No upcoming sessions',
              body: 'Sessions you join or host show up here.',
            ),
          );
        }

        // Pull to refresh (architecture.md § Data freshness).
        return RefreshIndicator(
          onRefresh: () => ref.refresh(mySessionsProvider.future),
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            itemCount: children.length,
            separatorBuilder: (context, index) => const SizedBox(height: 22),
            itemBuilder: (context, index) => children[index],
          ),
        );
      },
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
  const _GroupView(this.group);

  final _DayGroup group;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        TikumDateHeader(
          title: relativeDayTitle(group.sample),
          date: relativeDaySubtitle(group.sample),
        ),
        for (final s in group.sessions) SessionRow(s),
      ],
    );
  }
}

/// A session as a ticket row. [standalone] rows have no day header above
/// them (Home), so an upcoming one shows its day under the time, and the
/// location line shows the distance instead of the category.
class SessionRow extends StatelessWidget {
  const SessionRow(this.session, {super.key, this.standalone = false});

  final Session session;
  final bool standalone;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final status = listStatusOf(s);
    return TikumSessionListRow(
      status: status,
      timeLabel: timeLabel(s.startTime),
      untilLabel: switch (status) {
        TikumListStatus.ended => timeRangeLabel(s.startTime, s.endTime),
        TikumListStatus.upcoming when standalone => relativeDayTitle(
          s.startTime,
        ),
        _ => 'to ${timeLabel(s.endTime)}',
      },
      title: s.name,
      isHost: s.isHost,
      locationLine: standalone
          ? '${s.placeName} · ${distanceAreaLabel(s)}'
          : '${s.categoryLabel} · ${s.placeName} · ${s.area.name}',
      filled: s.takenCount,
      max: s.maxParticipants,
      reservedLabel: s.reservedSlots > 0 ? '${s.reservedSlots} reserved' : null,
      feeLabel: feeShort(s),
      note: listNoteOf(s),
      imagePath: s.coverImage,
      categoryColor: TikumColors.category(s.category.slug),
      onTap: () => openSession(context, s),
    );
  }
}
