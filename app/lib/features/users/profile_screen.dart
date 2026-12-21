import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart' show Me;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/profile_widgets.dart';
import '../../core/widgets/skeleton.dart';
import 'user_widgets.dart';

/// Toast after saving the edit profile form.
const String profileSavedMessage = 'Profile saved';

/// My profile (Figma 2a): profile pass, interests and the sessions I host.
/// The header's settings icon opens Settings; the friends stat pushes
/// Friends, so Back comes back here.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  Future<void> _edit(BuildContext context) async {
    final saved = await context.push<bool>('/profile/edit');
    if (saved == true && context.mounted) {
      showTikumToast(context, profileSavedMessage);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meAsync = ref.watch(meProvider);
    final me = meAsync.value;

    final Widget? body;
    if (me != null) {
      body = _ProfileBody(me: me, onEdit: () => _edit(context));
    } else if (meAsync.hasError) {
      body = const SingleChildScrollView(
        child: TikumEmptyState(
          icon: TikumIcons.alert,
          title: "Couldn't load your profile",
        ),
      );
    } else {
      body = null;
    }

    return Scaffold(
      appBar: TikumPageHeader(
        title: 'Profile',
        actionIcon: TikumIcons.settings,
        onAction: () => context.push('/settings'),
      ),
      body: TikumHandoff(
        solid: true,
        skeleton: const TikumProfileSkeleton(),
        child: body,
      ),
    );
  }
}

class _ProfileBody extends ConsumerWidget {
  const _ProfileBody({required this.me, required this.onEdit});

  final Me me;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hosting =
        ref.watch(userProfileProvider(me.id)).value?.hostingSoon ?? const [];

    return SingleChildScrollView(
      padding: TikumInsets.page,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: TikumSpace.xl,
        children: [
          TikumProfilePass(
            initials: me.initials,
            photoUrl: me.photoUrl,
            name: me.name,
            username: '@${me.username}',
            onEditProfile: onEdit,
            stats: [
              (
                '${me.attendedCount ?? 0} of ${me.attendanceRecordedCount ?? 0}',
                'attended',
              ),
              ('${me.hostedCount ?? 0}', 'hosted'),
              (
                '${me.friendsCount ?? 0}',
                me.friendsCount == 1 ? 'friend' : 'friends',
              ),
            ],
            onStatTap: (i) {
              // A count of 0 opens too: the page shows an empty state.
              if (i == 0) {
                context.push('/user/${me.id}/sessions?tab=attended');
              } else if (i == 1) {
                context.push('/user/${me.id}/sessions?tab=hosted');
              } else if (i == 2) {
                context.push('/friends');
              }
            },
          ),
          if (me.interests.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: TikumSpace.sm,
              children: [
                Semantics(
                  header: true,
                  child: Text('Interests', style: TikumText.title18),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in me.interests)
                      TikumChip(
                        label: c.name,
                        selected: true,
                        style: TikumChipStyle.category,
                        size: TikumChipSize.small,
                        categorySlug: c.slug,
                        onTap: null,
                      ),
                  ],
                ),
              ],
            ),
          if (hosting.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: TikumSpace.sm,
              children: [
                Semantics(
                  header: true,
                  child: Text('Hosting soon', style: TikumText.title18),
                ),
                for (final s in hosting) HostedSessionRow(session: s),
              ],
            ),
          if (kDebugMode)
            Wrap(
              spacing: 12,
              runSpacing: TikumSpace.sm,
              alignment: WrapAlignment.center,
              children: [
                TikumButton(
                  label: 'Component gallery',
                  variant: TikumButtonVariant.secondary,
                  size: TikumButtonSize.medium,
                  expand: false,
                  onPressed: () => context.push('/dev/components'),
                ),
                TikumButton(
                  label: 'Figma frames',
                  variant: TikumButtonVariant.secondary,
                  size: TikumButtonSize.medium,
                  expand: false,
                  onPressed: () => context.push('/dev/frames'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
