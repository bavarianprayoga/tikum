import 'package:material_ui/material_ui.dart';

import '../../core/widgets/bars.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';

class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      appBar: TikumPageHeader(title: 'Notifications'),
      body: Center(
        child: TikumEmptyState(
          icon: TikumIcons.bell,
          title: 'Notifications',
          body: 'Coming in milestone 5.',
        ),
      ),
    );
  }
}
