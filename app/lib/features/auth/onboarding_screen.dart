import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/router.dart' show fadeInHomeOnce, inAppLink;
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/rows.dart';
import 'auth_state.dart';

/// 1c Onboarding: pick interests. Shown after sign up and when the account
/// has no profile yet (redirect), where Continue and Skip create the profile
/// with POST /me, and from the Home "Choose interests" banner (pushed),
/// where Continue saves the interests with PATCH /me.
///
/// Without a username yet (a Google sign-up, me.md) it starts with a
/// Username step, which can't be skipped; the interests come after it. A
/// username POST /me refuses goes back to that step with the error.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  /// Category ids.
  final _selected = <int>{};
  bool _saving = false;

  /// Set when there is a Username step: from the start when sign-up stored
  /// none, and after `409 USERNAME_TAKEN` or an invalid username, pre-filled
  /// with the one tried.
  TextEditingController? _username;
  String? _usernameError;

  /// Whether the Username step is showing.
  bool _onUsernameStep = false;

  @override
  void initState() {
    super.initState();
    if (ref.read(authProvider).needsOnboarding &&
        ref.read(authProvider.notifier).onboardingProfile.username.isEmpty) {
      _username = TextEditingController();
      _onUsernameStep = true;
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

  /// Pushed from the Home banner: back there. Otherwise on to the link that
  /// led to sign-up (`?from=`, router.dart), or Home.
  void _close() {
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      final from = GoRouterState.of(context).uri.queryParameters['from'];
      final target = inAppLink(from) ?? '/home';
      if (Uri.parse(target).path == '/home') fadeInHomeOnce();
      context.go(target);
    }
  }

  /// The username as POST /me takes it: lowercase, without @.
  String? get _typedUsername =>
      _username?.text.trim().replaceFirst('@', '').toLowerCase();

  /// The Username step's Continue: checks the rule here; availability is
  /// checked by POST /me at the end.
  void _confirmUsername() {
    final username = _typedUsername ?? '';
    final error = username.isEmpty
        ? usernameRequiredMessage
        : !isValidUsername(username)
        ? invalidUsernameMessage
        : null;
    setState(() {
      _usernameError = error;
      if (error == null) _onUsernameStep = false;
    });
    if (error == null) FocusScope.of(context).unfocus();
  }

  /// Back to the Username step with [error]. Call inside setState.
  void _showUsernameStep(String error) {
    _username ??= TextEditingController(
      text: ref.read(authProvider.notifier).onboardingProfile.username,
    );
    _usernameError = error;
    _onUsernameStep = true;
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
    final username = _typedUsername ?? draft.username;
    if (createsProfile && username.isEmpty) {
      setState(() => _showUsernameStep(usernameRequiredMessage));
      return;
    }
    setState(() => _saving = true);
    try {
      if (createsProfile) {
        await me.create(
          username: username,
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
          _showUsernameStep(e.message);
        } else if (e.code == 'VALIDATION_FAILED' &&
            e.issues.any((i) => i.path.firstOrNull == 'username')) {
          _showUsernameStep(invalidUsernameMessage);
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
    // Back on the interests goes to the Username step, when there is one.
    final backToUsername = _username != null && !_onUsernameStep;
    return PopScope(
      canPop: !backToUsername,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && backToUsername && !_saving) {
          setState(() => _onUsernameStep = true);
        }
      },
      child: _steps(
        context,
        _onUsernameStep
            ? KeyedSubtree(
                key: const ValueKey('username-step'),
                child: _usernameStep(context),
              )
            : KeyedSubtree(
                key: const ValueKey('interests-step'),
                child: _interestsStep(context, backToUsername: backToUsername),
              ),
      ),
    );
  }

  /// Username ↔ interests as a shared-axis move: the new step slides 30 dp
  /// in from the right and fades in while the old one leaves to the left
  /// (medium); Back runs it the other way.
  Widget _steps(BuildContext context, Widget current) {
    // Only the interests come after a step; the Username step is reached
    // going back.
    final sign = _onUsernameStep ? -1.0 : 1.0;
    return AnimatedSwitcher(
      duration: TikumMotion.of(context, TikumMotion.medium),
      switchInCurve: TikumMotion.standard,
      switchOutCurve: TikumMotion.standard,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        fit: StackFit.expand,
        children: [...previousChildren, ?currentChild],
      ),
      transitionBuilder: (child, animation) {
        final incoming = child.key == current.key;
        final dx = incoming ? sign * 30 : -sign * 30;
        return IgnorePointer(
          ignoring: !incoming,
          child: ExcludeSemantics(
            excluding: !incoming,
            child: FadeTransition(
              opacity: animation,
              child: AnimatedBuilder(
                animation: animation,
                builder: (context, child) => Transform.translate(
                  offset: Offset(dx * (1 - animation.value), 0),
                  child: child,
                ),
                child: child,
              ),
            ),
          ),
        );
      },
      child: current,
    );
  }

  Widget _usernameStep(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ListView(
                // The interests step's top, below its Skip row.
                padding: const EdgeInsets.fromLTRB(16, 56, 16, 24),
                children: [
                  Semantics(
                    header: true,
                    child: Text('Choose a username', style: TikumText.title24),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'People find and mention you by it. You can change it '
                    'later in Edit profile.',
                    style: TikumText.body14.copyWith(
                      color: context.colors.inkMuted,
                    ),
                  ),
                  const SizedBox(height: 20),
                  TikumTextField(
                    label: 'Username',
                    hint: '@username',
                    controller: _username,
                    errorText: _usernameError,
                    textInputAction: TextInputAction.done,
                    onChanged: (_) {
                      if (_usernameError != null) {
                        setState(() => _usernameError = null);
                      }
                    },
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + bottomInset),
              child: TikumButton(
                label: 'Continue',
                onPressed: _saving ? null : _confirmUsername,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _interestsStep(BuildContext context, {required bool backToUsername}) {
    final categories = ref.watch(categoriesProvider);
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                // Like TikumPageHeader's back.
                if (backToUsername)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Semantics(
                      button: true,
                      label: 'Back',
                      excludeSemantics: true,
                      child: InkWell(
                        onTap: _saving
                            ? null
                            : () => setState(() => _onUsernameStep = true),
                        customBorder: const CircleBorder(),
                        child: const SizedBox(
                          width: 48,
                          height: 48,
                          child: Center(
                            child: TikumIcon(TikumIcons.chevronLeft),
                          ),
                        ),
                      ),
                    ),
                  ),
                const Spacer(),
                Semantics(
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
              ],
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
