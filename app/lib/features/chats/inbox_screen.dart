import 'package:material_ui/material_ui.dart';

import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';

class InboxScreen extends StatelessWidget {
  const InboxScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: TikumEmptyState(
        icon: TikumIcons.inbox,
        title: 'Inbox',
        body: 'Coming in milestone 4.',
      ),
    );
  }
}
