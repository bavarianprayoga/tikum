import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/rows.dart';
import 'auth_state.dart';

/// 1c Onboarding: pick interests. Shown after sign up (redirect) and from the
/// Home "Choose interests" banner (pushed).
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final _selected = <String>{};
  bool _saving = false;

  void _leave() {
    ref.read(authProvider.notifier).finishOnboarding();
    _close();
  }

  void _close() {
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  Future<void> _continue() async {
    setState(() => _saving = true);
    // Read before the await: the screen may be gone when the save answers.
    final auth = ref.read(authProvider.notifier);
    try {
      await ref.read(meProvider.notifier).setInterests(_selected.toList());
    } on TikumApiException catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showTikumToast(context, e.message);
      }
      return;
    }
    auth.finishOnboarding();
    _close();
  }

  void _toggle(String slug) {
    setState(() {
      if (!_selected.remove(slug)) _selected.add(slug);
    });
  }

  @override
  Widget build(BuildContext context) {
    final categories = ref.watch(categoriesProvider);
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: Semantics(
                button: true,
                child: InkWell(
                  onTap: _saving ? null : _leave,
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    child: Text(
                      'Skip',
                      style: TikumText.body15Medium.copyWith(
                        color: context.colors.inkMuted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  Semantics(
                    header: true,
                    child: Text('What are you into?', style: TikumText.title24),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Pick your interests to get session recommendations.',
                    style: TikumText.body14.copyWith(
                      color: context.colors.inkMuted,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ...categories.when(
                    data: (list) => [
                      for (final c in list) ...[
                        TikumInterestRow(
                          label: c.name,
                          activities: c.activities ?? '',
                          imagePath: c.imagePath,
                          categoryColor: TikumColors.category(c.slug),
                          selected: _selected.contains(c.slug),
                          onTap: () => _toggle(c.slug),
                        ),
                        const SizedBox(height: 10),
                      ],
                    ],
                    loading: () => const [
                      Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    ],
                    error: (error, _) => [
                      Text(
                        'Could not load categories.',
                        style: TikumText.body14.copyWith(
                          color: TikumColors.alert,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + bottomInset),
              child: TikumButton(
                label: 'Continue',
                onPressed: _saving ? null : _continue,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
