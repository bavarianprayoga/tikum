import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/clock.dart';
import '../../core/format.dart';
import '../../core/models/session.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/skeleton.dart';
import '../../core/widgets/ticket.dart';
import '../discover/browse_session_card.dart' show openSession;

/// The session an invite link in a message points to, as a ticket stub
/// inside the bubble (the parts of Home's ticket wallet): the category
/// date block, a perforation, then the title, "Sat 07:00 · place" and
/// "5 of 8 going · 1 reserved" (joined people, then reserved spots). The
/// whole stub opens the session. A shimmering stub while it loads; nothing
/// when it can't be loaded, e.g. a deleted session: the link in the bubble
/// still opens the session page.
class SessionLinkPreview extends ConsumerWidget {
  const SessionLinkPreview(this.sessionId, {super.key, this.mine = false});

  final String sessionId;

  /// In my (accent) bubble.
  final bool mine;

  /// The stub's least width (a bubble can make it wider).
  static const double width = 232;

  /// The stub's height at the default text size, and the loading stub's.
  static const double loadingHeight = 76;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider(sessionId));
    final value = session.value;
    if (value != null) return _TicketStub(value, mine: mine);
    if (session.hasError) return const SizedBox.shrink();
    return Semantics(
      container: true,
      label: 'Loading session',
      excludeSemantics: true,
      child: const TikumShimmer(
        child: TikumSkeletonBox(
          width: width,
          height: loadingHeight,
          radius: 12,
        ),
      ),
    );
  }
}

class _TicketStub extends StatelessWidget {
  const _TicketStub(this.session, {required this.mine});

  final Session session;
  final bool mine;

  static const _radius = BorderRadius.all(Radius.circular(12));

  /// Black 20% over my accent bubble.
  static const _shade = Color(0x33000000);

  @override
  Widget build(BuildContext context) {
    final s = session;
    final colors = context.colors;
    final start = s.startTime;
    final day = '${toJakarta(start).day}';
    final month = shortDateLabel(start).split(' ').last.toUpperCase();
    final when = '${dayLabel(start).split(' ').first} ${timeLabel(start)}';
    final where = s.placeName.isEmpty ? when : '$when · ${s.placeName}';
    final going = [
      '${s.joinedCount} of ${s.maxParticipants} going',
      if (s.reservedSlots > 0) '${s.reservedSlots} reserved',
    ].join(' · ');

    final fill = mine
        ? Color.alphaBlend(_shade, TikumColors.accent)
        : colors.surface;
    final behind = mine ? TikumColors.accent : colors.surfaceMuted;
    final ink = mine ? TikumColors.onColor : colors.ink;
    final muted = mine
        ? TikumColors.onColor.withValues(alpha: 0.78)
        : colors.inkMuted;
    final date = TikumText.tag12.copyWith(
      letterSpacing: 0,
      height: 1,
      color: TikumColors.onColor,
    );
    final line = TikumText.body12.copyWith(height: 1.35, color: muted);
    void open() => openSession(context, s);

    return Semantics(
      button: true,
      label:
          '${s.name}, ${dayLabel(start)} ${timeLabel(start)}'
          '${s.placeName.isEmpty ? '' : ', ${s.placeName}'}, $going. '
          'Open session',
      onTap: open,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: SessionLinkPreview.width,
          minHeight: SessionLinkPreview.loadingHeight,
        ),
        child: Material(
          color: fill,
          borderRadius: _radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: open,
            child: Stack(
              alignment: AlignmentDirectional.centerStart,
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 56,
                  child: ColoredBox(
                    color: TikumColors.category(s.category.slug),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            day,
                            maxLines: 1,
                            style: date.copyWith(fontSize: 28),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            month,
                            maxLines: 1,
                            style: date.copyWith(
                              fontSize: 13,
                              letterSpacing: 13 * 0.06,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 56,
                  top: 0,
                  bottom: 0,
                  child: TikumPerforation(
                    vertical: true,
                    color: fill,
                    notchColor: behind,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(76, 10, 12, 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 1,
                    children: [
                      Text(
                        s.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TikumText.body14SemiBold.copyWith(
                          height: 1.3,
                          color: ink,
                        ),
                      ),
                      Text(
                        where,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: line,
                      ),
                      Text(
                        going,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: line,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
