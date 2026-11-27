import 'package:material_ui/material_ui.dart';

import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';

class MySessionsScreen extends StatelessWidget {
  const MySessionsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: TikumEmptyState(
        icon: TikumIcons.sessions,
        title: 'Sessions',
        body: 'Coming in milestone 2.',
      ),
    );
  }
}
