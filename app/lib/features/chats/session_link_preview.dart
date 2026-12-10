import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/widgets/skeleton.dart';
import '../discover/browse_session_card.dart';

/// The session an invite link in a message points to, as the session card
/// of Home and Discover (240 wide); a tap opens the session. A shimmering
/// card while it loads. Nothing when it can't be loaded, e.g. a deleted
/// session: the link in the bubble still opens the session page.
class SessionLinkPreview extends ConsumerWidget {
  const SessionLinkPreview(
    this.sessionId, {
    super.key,
    required this.heroSurface,
  });

  final String sessionId;

  /// The [sessionHeroTag] surface, unique per message: one session can be
  /// linked from several messages on one screen.
  final String heroSurface;

  static const double width = 240;

  /// The card's height at the default text size.
  static const double loadingHeight = 277;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider(sessionId));
    final value = session.value;
    if (value != null) {
      return BrowseSessionCard(
        value,
        width: width,
        heroTag: sessionHeroTag(heroSurface, sessionId),
      );
    }
    if (session.hasError) return const SizedBox.shrink();
    return Semantics(
      container: true,
      label: 'Loading session',
      excludeSemantics: true,
      child: const TikumShimmer(
        child: TikumSkeletonBox(
          width: width,
          height: loadingHeight,
          radius: 14,
        ),
      ),
    );
  }
}
