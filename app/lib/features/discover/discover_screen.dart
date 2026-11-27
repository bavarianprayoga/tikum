import 'package:material_ui/material_ui.dart';

import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';

class DiscoverScreen extends StatelessWidget {
  const DiscoverScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: TikumEmptyState(
        icon: TikumIcons.discover,
        title: 'Discover',
        body: 'Coming in milestone 2.',
      ),
    );
  }
}
