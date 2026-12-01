import 'package:material_ui/material_ui.dart';

import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: TikumEmptyState(
        icon: TikumIcons.home,
        title: 'Home',
        body: 'Coming in milestone 2.',
      ),
    );
  }
}
