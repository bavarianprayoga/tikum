import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/rows.dart';
import 'auth_state.dart';

/// 1c Onboarding: pick interests. Shown after sign up and when the account
/// has no profile yet (redirect), where Continue and Skip create the profile
/// with POST /me, and from the Home "Choose interests" banner (pushed),
/// where Continue saves the interests with PATCH /me.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  /// Category ids.
  final _selected = <int>{};
  bool _saving = false;

  /// Shown after `409 USERNAME_TAKEN`, pre-filled with the username tried,
  /// and from the start when sign-up stored none (a Google sign-up picks it
  /// here, me.md).
  TextEditingController? _username;
  String? _usernameError;

  @override
  void initState() {
    super.initState();
    if (ref.read(authProvider).needsOnboarding &&
        ref.read(authProvider.notifier).onboardingProfile.username.isEmpty) {
      _username = TextEditingController();
    }
  }

  @override
  void dispose() {
    _username?.dispose();
    super.dispose();
  }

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

  /// Skip: without a profile it is created without interests.
  void _skip() {
    if (ref.read(authProvider).needsOnboarding) {
      _save(const []);
    } else {
      _leave();
    }
  }

  Future<void> _save(List<int> categoryIds) async {
    // Read before the await: the screen may be gone when the save answers.
    final auth = ref.read(authProvider.notifier);
    final me = ref.read(meProvider.notifier);
    final createsProfile = ref.read(authProvider).needsOnboarding;
    final draft = auth.onboardingProfile;
    final username = _username?.text.trim().replaceFirst('@', '');
    if (createsProfile && (username ?? draft.username).isEmpty) {
      setState(() => _usernameError = 'Choose a username');
      return;
    }
    setState(() => _saving = true);
    try {
      if (createsProfile) {
        await me.create(
          username: username ?? draft.username,
          name: draft.name,
          interestCategoryIds: categoryIds,
        );
      } else {
        await me.setInterests(categoryIds);
      }
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        if (e.code == 'USERNAME_TAKEN' || e.message == usernameTakenError) {
          _username ??= TextEditingController(text: draft.username);
          _usernameError = e.message;
        } else if (e.code == 'VALIDATION_FAILED' &&
            e.issues.any((i) => i.path.firstOrNull == 'username')) {
          _username ??= TextEditingController(text: draft.username);
          _usernameError = invalidUsernameMessage;
        } else {
          showTikumToast(context, e.message);
        }
      });
      return;
    }
    auth.finishOnboarding();
    _close();
  }

  void _toggle(int categoryId) {
    setState(() {
      if (!_selected.remove(categoryId)) _selected.add(categoryId);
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
                  onTap: _saving ? null : _skip,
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
                          selected: _selected.contains(c.id),
                          onTap: () => _toggle(c.id),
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
            if (_username case final username?)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: TikumTextField(
                  label: 'Username',
                  controller: username,
                  errorText: _usernameError,
                  onChanged: (_) {
                    if (_usernameError != null) {
                      setState(() => _usernameError = null);
                    }
                  },
                ),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + bottomInset),
              child: TikumButton(
                label: 'Continue',
                onPressed: _saving ? null : () => _save(_selected.toList()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
