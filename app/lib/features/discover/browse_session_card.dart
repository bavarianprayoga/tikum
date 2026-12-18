import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/session.dart';
import '../../core/theme.dart';
import '../../core/widgets/ticket.dart';
import '../sessions/session_detail_screen.dart' show SessionRouteExtra;

// Loading skeleton for every browse list; callers import it from here.
export '../../core/widgets/skeleton.dart'
    show BrowseLoading, BrowseLoadingLayout;

/// The ticket [Hero] tag prefix of [sessionId] on [surface] (`home-now`,
/// `home-<section key>`, `home-tickets`, `category`, `search`, `sessions`):
/// a session shown twice on one screen gets two tags.
String sessionHeroTag(String surface, String sessionId) =>
    'session-cover-$surface-$sessionId';

/// Opens the session details screen. It draws [session] until the fresh
/// copy loads, and its ticket receives the pieces tagged with [heroTag].
void openSession(BuildContext context, Session session, {String? heroTag}) {
  context.push(
    '/session/${session.id}',
    extra: SessionRouteExtra(session: session, heroTag: heroTag),
  );
}

/// [TikumSessionCard] filled from a [Session]; tap opens the session.
/// [width] in horizontal lists, null = fill width. [heroTag]: see
/// [sessionHeroTag].
class BrowseSessionCard extends StatelessWidget {
  const BrowseSessionCard(this.session, {super.key, this.width, this.heroTag});

  final Session session;
  final double? width;
  final String? heroTag;

  @override
  Widget build(BuildContext context) {
    final s = session;
    return TikumSessionCard(
      categoryName: s.categoryLabel,
      categoryColor: TikumColors.category(s.category.slug),
      whenLabel: cardWhenLabel(s.startTime),
      title: s.name,
      imagePath: s.coverImage,
      venue: s.placeName,
      area: s.area.district,
      distance: s.distanceKm == null ? null : distanceLabel(s.distanceKm!),
      feeLabel: feeLine(s),
      filled: s.takenCount,
      max: s.maxParticipants,
      hostLabel: hostedByLabel(s),
      width: width,
      heroTag: heroTag,
      onTap: () => openSession(context, s, heroTag: heroTag),
    );
  }
}
