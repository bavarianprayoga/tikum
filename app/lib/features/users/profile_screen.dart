import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const TikumPageHeader(title: 'Profile'),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const TikumEmptyState(
              icon: TikumIcons.user,
              title: 'Profile',
              body: 'Coming in milestone 5.',
            ),
            if (kDebugMode)
              Wrap(
                spacing: 12,
                runSpacing: 12,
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
      ),
    );
  }
}
