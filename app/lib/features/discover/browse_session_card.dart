import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/session.dart';
import '../../core/theme.dart';
import '../../core/widgets/ticket.dart';

// Loading skeleton for every browse list; callers import it from here.
export '../../core/widgets/skeleton.dart'
    show BrowseLoading, BrowseLoadingLayout;

/// Opens the session details screen.
void openSession(BuildContext context, Session session) {
  context.push('/session/${session.id}');
}

/// [TikumSessionCard] filled from a [Session]; tap opens the session.
/// [width] 240 in horizontal lists, null = fill width.
class BrowseSessionCard extends StatelessWidget {
  const BrowseSessionCard(this.session, {super.key, this.width});

  final Session session;
  final double? width;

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
      distanceArea: distanceAreaLabel(s),
      feeLabel: feeLine(s),
      filled: s.takenCount,
      max: s.maxParticipants,
      hostLabel: hostedByLabel(s),
      width: width,
      onTap: () => openSession(context, s),
    );
  }
}
