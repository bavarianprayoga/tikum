import 'package:material_ui/material_ui.dart';

import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';

class CreateSessionScreen extends StatelessWidget {
  const CreateSessionScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: TikumEmptyState(
        icon: TikumIcons.plus,
        title: 'Create',
        body: 'Coming in milestone 3.',
      ),
    );
  }
}
