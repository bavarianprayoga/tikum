import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/ticket.dart';
import '../chats/chat_navigation.dart';
import '../discover/browse_session_card.dart';

/// 4a Home (interests set) / 4b Home (no interests: banner + popular near you).
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = ref.watch(homeFeedProvider);
    final meAsync = ref.watch(meProvider);
    final Me? me = meAsync.hasValue ? meAsync.requireValue : null;

    return feed.when(
      loading: () => const BrowseLoading(),
      error: (error, _) => const Center(
        child: TikumEmptyState(
          icon: TikumIcons.alert,
          title: "Couldn't load Home",
          body: 'Try again in a moment.',
        ),
      ),
      data: (data) {
        final hasInterests =
            me?.hasInterests ?? (data.section('recommended') != null);
        final children = <Widget>[
          if (data.happeningNow case final now?) _HappeningNow(now),
          if (!hasInterests) const _InterestsBanner(),
          for (final section in data.sections)
            if (section.sessions.isNotEmpty)
              _HomeSectionView(section, homeDistrict: me?.homeDistrict?.name),
        ];
        // Pull to refresh (architecture.md § Data freshness).
        return RefreshIndicator(
          onRefresh: () => ref.refresh(homeFeedProvider.future),
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
            itemCount: children.length,
            separatorBuilder: (context, index) => const SizedBox(height: 20),
            itemBuilder: (context, index) => children[index],
          ),
        );
      },
    );
  }
}

class _HappeningNow extends ConsumerWidget {
  const _HappeningNow(this.session);

  final Session session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = session;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const TikumSectionHeader('Happening now'),
        const SizedBox(height: 12),
        TikumHeroTicket(
          categoryName: s.categoryLabel,
          categoryColor: TikumColors.category(s.category.slug),
          whenLabel: 'Ongoing · to ${timeLabel(s.endTime)}',
          title: s.name,
          imagePath: s.coverImage,
          locationLine: '${s.placeName} · ${distanceAreaLabel(s)}',
          feeLabel: feeLine(s),
          filled: s.takenCount,
          max: s.maxParticipants,
          hostLabel: hostedByLabel(s),
          actionLabel: 'Open chat',
          onAction: () => openSessionChat(context, ref, s.id),
          onTap: () => openSession(context, s),
        ),
      ],
    );
  }
}

/// 4b Accent banner asking for interests.
class _InterestsBanner extends StatelessWidget {
  const _InterestsBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: TikumColors.accent,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Text(
            'Get sessions picked for you',
            style: TikumText.body15SemiBold.copyWith(
              color: TikumColors.onColor,
            ),
          ),
          Text(
            'Choose your interests to see recommendations here.',
            style: TikumText.body13.copyWith(color: TikumColors.onColor),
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

class _HomeSectionView extends StatelessWidget {
  const _HomeSectionView(this.section, {this.homeDistrict});

  final HomeSection section;

  /// The caller's home district name, for "Sessions near …".
  final String? homeDistrict;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TikumSectionHeader(
          section.title,
          subtitle: section.subtitle(homeDistrict: homeDistrict),
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              for (final s in section.sessions)
                BrowseSessionCard(s, width: 240),
            ],
          ),
        ),
      ],
    );
  }
}
