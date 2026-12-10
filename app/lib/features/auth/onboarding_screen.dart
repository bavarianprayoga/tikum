import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/push.dart' show pushServiceProvider;
import '../../core/models/models.dart'
    show District, NotificationSetting, notificationDefaults;
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/router.dart' show fadeInHomeOnce, inAppLink;
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/profile_widgets.dart';
import '../../core/widgets/rows.dart';
import 'auth_state.dart';

enum _Step { username, interests, location, notifications, display }

/// The steps after the username, with a dot each at the top.
const _dotSteps = [
  _Step.interests,
  _Step.location,
  _Step.notifications,
  _Step.display,
];

/// Live location, or a home area the user picks.
enum _LocationChoice { live, area }

/// 1c Onboarding. Shown after sign up and when the account has no profile
/// yet (redirect): interests, then where distances start from, push
/// notifications and display. Each step can be skipped; changes in Settings
/// later. Continue or Skip on the interests creates the profile with
/// POST /me; the steps after it save as they go (PATCH /me,
/// PUT /me/notification-settings, the device for display), and the last
/// one leaves for Home. The location and notification permissions are
/// asked on their steps, not when Home opens.
///
/// From the Home "Choose interests" banner (pushed) it's only the
/// interests, where Continue saves them with PATCH /me.
///
/// Without a username yet (a Google sign-up, me.md) it starts with a
/// Username step, which can't be skipped. A username POST /me refuses goes
/// back to that step with the error.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  /// Category ids.
  final _selected = <int>{};
  bool _saving = false;

  /// Whether this is the onboarding of a new account (all the steps), not
  /// the interests from the Home banner.
  late final bool _newAccount = ref.read(authProvider).needsOnboarding;

  /// Set once POST /me answered: the later steps save to the profile, and
  /// the interests save with PATCH /me if the user goes back to them.
  bool _profileCreated = false;

  /// Set when there is a Username step: from the start when sign-up stored
  /// none, and after `409 USERNAME_TAKEN` or an invalid username, pre-filled
  /// with the one tried.
  TextEditingController? _username;
  String? _usernameError;

  late _Step _step;

  _LocationChoice? _locationChoice;
  District? _area;
  final _areaSearch = TextEditingController();
  String _areaQuery = '';

  /// The Notifications step's toggles.
  final Map<String, bool> _notify = {...notificationDefaults};

  @override
  void initState() {
    super.initState();
    _step = _Step.interests;
    if (_newAccount &&
        ref.read(authProvider.notifier).onboardingProfile.username.isEmpty) {
      _username = TextEditingController();
      _step = _Step.username;
    }
  }

  @override
  void dispose() {
    _username?.dispose();
    _areaSearch.dispose();
    super.dispose();
  }

  /// The step Back goes to, or null on the first one.
  _Step? get _previous => switch (_step) {
    _Step.username => null,
    _Step.interests =>
      _username != null && !_profileCreated ? _Step.username : null,
    _Step.location => _Step.interests,
    _Step.notifications => _Step.location,
    _Step.display => _Step.notifications,
  };

  /// Whether the last step change went forward, for the slide direction.
  bool _forward = true;

  /// Call inside setState.
  void _setStep(_Step step) {
    _forward = step.index >= _step.index;
    _step = step;
  }

  void _goTo(_Step step) {
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = false;
      _setStep(step);
    });
  }

  /// Done with onboarding: on to Home (or where the user came from).
  void _finish() {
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

  /// Runs [action] with the buttons off; a refusal shows as a toast and
  /// keeps the step. Returns whether it went through.
  Future<bool> _attempt(Future<void> Function() action) async {
    setState(() => _saving = true);
    try {
      await action();
      return true;
    } on TikumApiException catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showTikumToast(context, e.message);
      }
      return false;
    }
  }

  // ------------------------------------------------------------ username

  /// The username as POST /me takes it: lowercase, without @.
  String? get _typedUsername =>
      _username?.text.trim().replaceFirst('@', '').toLowerCase();

  /// The Username step's Continue: checks the rule here; availability is
  /// checked by POST /me after the interests.
  void _confirmUsername() {
    final username = _typedUsername ?? '';
    final error = username.isEmpty
        ? usernameRequiredMessage
        : !isValidUsername(username)
        ? invalidUsernameMessage
        : null;
    setState(() {
      _usernameError = error;
      if (error == null) _setStep(_Step.interests);
    });
    if (error == null) FocusScope.of(context).unfocus();
  }

  /// Back to the Username step with [error]. Call inside setState.
  void _showUsernameStep(String error) {
    _username ??= TextEditingController(
      text: ref.read(authProvider.notifier).onboardingProfile.username,
    );
    _usernameError = error;
    _setStep(_Step.username);
  }

  // ------------------------------------------------------------ interests

  /// Skip: a new account's profile is created without interests.
  void _skipInterests() {
    if (!_newAccount) {
      _close();
    } else if (_profileCreated) {
      _goTo(_Step.location);
    } else {
      _saveInterests(const []);
    }
  }

  Future<void> _saveInterests(List<int> categoryIds) async {
    // Read before the await: the screen may be gone when the save answers.
    final auth = ref.read(authProvider.notifier);
    final me = ref.read(meProvider.notifier);
    final createsProfile = _newAccount && !_profileCreated;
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
        _profileCreated = true;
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
    if (!mounted) return;
    if (_newAccount) {
      _goTo(_Step.location);
    } else {
      _close();
    }
  }

  void _toggle(int categoryId) {
    setState(() {
      if (!_selected.remove(categoryId)) _selected.add(categoryId);
    });
  }

  // ------------------------------------------------------------ location

  bool get _locationReady => switch (_locationChoice) {
    _LocationChoice.live => true,
    _LocationChoice.area => _area != null,
    null => false,
  };

  /// Live: asks for the permission and reads the position, staying here
  /// with a toast when there is none. Area: saves it as the home area.
  Future<void> _saveLocation() async {
    if (_locationChoice == _LocationChoice.live) {
      setState(() => _saving = true);
      final point = await ref
          .read(currentLocationProvider.notifier)
          .locate(ask: true);
      if (!mounted) return;
      if (point == null) {
        setState(() => _saving = false);
        showTikumToast(context, "Couldn't get your location");
        return;
      }
      _goTo(_Step.notifications);
      return;
    }
    final code = _area!.code;
    final saved = await _attempt(() async {
      if (ref.read(meProvider).value?.homeDistrict?.code == code) return;
      await ref
          .read(settingsActionsProvider)
          .updateProfile(homeDistrictCode: code);
    });
    if (saved && mounted) _goTo(_Step.notifications);
  }

  // ------------------------------------------------------------ notifications

  bool get _anyNotification => _notify.values.any((on) => on);

  /// Saves the toggles that differ from a new profile's, then asks for the
  /// permission when one is on.
  Future<void> _saveNotifications() async {
    final changed = [
      for (final MapEntry(key: type, value: on) in _notify.entries)
        if (on != notificationDefaults[type])
          NotificationSetting(type: type, isEnabled: on),
    ];
    final saved = await _attempt(() async {
      if (changed.isEmpty) return;
      await ref.read(settingsActionsProvider).updateSettings(changed);
    });
    if (!saved) return;
    await ref
        .read(pushServiceProvider)
        ?.askPermissionInOnboarding(ask: _anyNotification);
    if (mounted) _goTo(_Step.display);
  }

  /// Skip keeps the defaults and doesn't ask for the permission now.
  Future<void> _skipNotifications() async {
    await ref.read(pushServiceProvider)?.askPermissionInOnboarding(ask: false);
    if (mounted) _goTo(_Step.display);
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final previous = _previous;
    return PopScope(
      canPop: previous == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && previous != null && !_saving) _goTo(previous);
      },
      child: _steps(
        context,
        KeyedSubtree(
          key: ValueKey(_step),
          child: switch (_step) {
            _Step.username => _usernameStep(context),
            _Step.interests => _interestsStep(context),
            _Step.location => _locationStep(context),
            _Step.notifications => _notificationsStep(context),
            _Step.display => _displayStep(context),
          },
        ),
      ),
    );
  }

  /// One step to the next as a shared-axis move: the new step slides 30 dp
  /// in from the right and fades in while the old one leaves to the left
  /// (medium); Back runs it the other way.
  Widget _steps(BuildContext context, Widget current) {
    final sign = _forward ? 1.0 : -1.0;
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

  /// A step after the username: Back, the step dots and Skip on top, a
  /// title and subtitle, [children] scrolling, and [button] at the bottom.
  Widget _stepPage(
    BuildContext context, {
    required String title,
    required String subtitle,
    required VoidCallback onSkip,
    required List<Widget> children,
    required Widget button,
  }) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final previous = _previous;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 48,
              child: Stack(
                children: [
                  if (_newAccount)
                    Center(
                      child: _StepDots(
                        count: _dotSteps.length,
                        current: _dotSteps.indexOf(_step),
                      ),
                    ),
                  // Like TikumPageHeader's back.
                  if (previous != null)
                    Positioned(
                      left: 4,
                      top: 0,
                      bottom: 0,
                      child: Semantics(
                        button: true,
                        label: 'Back',
                        excludeSemantics: true,
                        child: InkWell(
                          onTap: _saving ? null : () => _goTo(previous),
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
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    child: Semantics(
                      button: true,
                      child: InkWell(
                        onTap: _saving ? null : onSkip,
                        borderRadius: BorderRadius.circular(8),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Center(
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
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  Semantics(
                    header: true,
                    child: Text(title, style: TikumText.title24),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    subtitle,
                    style: TikumText.body14.copyWith(
                      color: context.colors.inkMuted,
                    ),
                  ),
                  ...children,
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + bottomInset),
              child: button,
            ),
          ],
        ),
      ),
    );
  }

  Widget _interestsStep(BuildContext context) {
    final categories = ref.watch(categoriesProvider);
    return _stepPage(
      context,
      title: 'What are you into?',
      subtitle: 'Pick your interests to get session recommendations.',
      onSkip: _skipInterests,
      button: TikumButton(
        label: 'Continue',
        onPressed: _saving ? null : () => _saveInterests(_selected.toList()),
      ),
      children: [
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
              style: TikumText.body14.copyWith(color: TikumColors.alert),
            ),
          ],
        ),
      ],
    );
  }

  Widget _locationStep(BuildContext context) {
    final choice = _locationChoice;
    return _stepPage(
      context,
      title: 'Where are you?',
      subtitle: 'We use it to show how far sessions are from you.',
      onSkip: () => _goTo(_Step.notifications),
      button: TikumButton(
        label: 'Continue',
        onPressed: _saving || !_locationReady ? null : _saveLocation,
      ),
      children: [
        const SizedBox(height: 20),
        _OptionCard(
          key: const ValueKey('location-live'),
          icon: TikumIcons.locate,
          title: 'Use my live location',
          description:
              'Distances from where you are. Android asks for permission '
              'next.',
          selected: choice == _LocationChoice.live,
          onTap: () => setState(() => _locationChoice = _LocationChoice.live),
        ),
        const SizedBox(height: 10),
        _OptionCard(
          key: const ValueKey('location-area'),
          icon: TikumIcons.pin,
          title: 'Set my area myself',
          description: 'Distances start from the area you pick.',
          selected: choice == _LocationChoice.area,
          onTap: () => setState(() => _locationChoice = _LocationChoice.area),
        ),
        if (choice == _LocationChoice.area) ...[
          const SizedBox(height: 16),
          ..._areaPicker(context),
        ],
      ],
    );
  }

  /// The picked area with Change, or a search over the kecamatan list
  /// (GET /areas/districts, which needs no profile).
  List<Widget> _areaPicker(BuildContext context) {
    final area = _area;
    if (area != null) {
      return [
        Container(
          key: const ValueKey('picked-area'),
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
          decoration: BoxDecoration(
            color: context.colors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: context.colors.border),
          ),
          child: Row(
            children: [
              const TikumIcon(TikumIcons.pin, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(area.name, style: TikumText.body14Medium),
                    Text(
                      area.city,
                      style: TikumText.body13.copyWith(
                        color: context.colors.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: _saving
                    ? null
                    : () => setState(() {
                        _area = null;
                        _areaSearch.clear();
                        _areaQuery = '';
                      }),
                child: Text(
                  'Change',
                  style: TikumText.body14Medium.copyWith(
                    color: context.colors.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ];
    }
    final query = _areaQuery.trim().toLowerCase();
    final districts = ref.watch(districtsProvider);
    final matches = [
      for (final d in districts.value ?? const <District>[])
        if (query.isNotEmpty &&
            (d.name.toLowerCase().contains(query) ||
                d.city.toLowerCase().contains(query)))
          d,
    ];
    return [
      TikumSearchField(
        hint: 'Search your area, e.g. Tebet',
        controller: _areaSearch,
        autofocus: true,
        onChanged: (v) => setState(() => _areaQuery = v),
      ),
      const SizedBox(height: 4),
      if (districts.hasError && !districts.hasValue)
        _note(context, 'Could not load the areas.')
      else if (query.isNotEmpty && districts.hasValue && matches.isEmpty)
        _note(context, 'No area matches "${_areaQuery.trim()}".')
      else
        for (final d in matches.take(6))
          InkWell(
            key: ValueKey('area-${d.code}'),
            onTap: () {
              FocusScope.of(context).unfocus();
              setState(() => _area = d);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  const TikumIcon(TikumIcons.pin, size: 18),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        text: d.name,
                        style: TikumText.body14Medium,
                        children: [
                          TextSpan(
                            text: ', ${d.city}',
                            style: TikumText.body14.copyWith(
                              color: context.colors.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
    ];
  }

  Widget _note(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Text(
      text,
      style: TikumText.body13.copyWith(color: context.colors.inkMuted),
    ),
  );

  Widget _notificationsStep(BuildContext context) {
    final asksPermission =
        ref.watch(pushServiceProvider) != null && _anyNotification;
    return _stepPage(
      context,
      title: 'Stay in the loop',
      subtitle:
          'Pick what Tikum notifies you about. You can change it later in '
          'Settings.',
      onSkip: _skipNotifications,
      button: TikumButton(
        label: 'Continue',
        onPressed: _saving ? null : _saveNotifications,
      ),
      children: [
        const SizedBox(height: 20),
        TikumSettingsSection(
          label: 'Push notifications',
          children: [
            for (final (type, icon, label, description) in pushNotificationRows)
              TikumSettingsRow(
                key: ValueKey('setting-$type'),
                icon: icon,
                label: label,
                description: description,
                trailing: TikumSettingsTrailing.toggle,
                toggleValue: _notify[type] ?? false,
                onChanged: (on) => setState(() => _notify[type] = on),
              ),
          ],
        ),
        if (asksPermission) ...[
          const SizedBox(height: 12),
          Text(
            'Android asks for permission when you continue.',
            textAlign: TextAlign.center,
            style: TikumText.body13.copyWith(color: context.colors.inkMuted),
          ),
        ],
      ],
    );
  }

  Widget _displayStep(BuildContext context) {
    final theme = ref.watch(themeProvider);
    final textSize = ref.watch(textSizeProvider);
    return _stepPage(
      context,
      title: 'Make it comfortable',
      subtitle: 'Changes apply right away.',
      onSkip: _finish,
      button: TikumButton(
        label: 'Get started',
        onPressed: _saving ? null : _finish,
      ),
      children: [
        const SizedBox(height: 20),
        _fieldLabel(context, 'Theme'),
        const SizedBox(height: 8),
        // One height for the three, when a label wraps at a large size.
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, (value, label)) in const [
                ('dark', 'Dark'),
                ('light', 'Light'),
                ('system', 'Same as device'),
              ].indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: _ThemeCard(
                    key: ValueKey('theme-$value'),
                    theme: value,
                    label: label,
                    selected: theme == value,
                    onTap: () => ref.read(themeProvider.notifier).set(value),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        _fieldLabel(context, 'Text size'),
        const SizedBox(height: 8),
        _TextSizePicker(
          value: textSize,
          onChanged: (v) => ref.read(textSizeProvider.notifier).set(v),
        ),
      ],
    );
  }

  Widget _fieldLabel(BuildContext context, String text) => Text(
    text,
    style: TikumText.body13Medium.copyWith(color: context.colors.inkMuted),
  );
}

/// One dot per step after the username; the current one is a bar.
class _StepDots extends StatelessWidget {
  const _StepDots({required this.count, required this.current});

  final int count;
  final int current;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Step ${current + 1} of $count',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < count; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: i == current ? 18 : 6,
              height: 6,
              decoration: BoxDecoration(
                color: i == current
                    ? context.colors.ink
                    : context.colors.borderStrong,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
        ],
      ),
    );
  }
}

/// A bordered choice with an icon, a title and a description; a radio on
/// the right.
class _OptionCard extends StatelessWidget {
  const _OptionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.selected,
    required this.onTap,
  });

  final TikumIcons icon;
  final String title;
  final String description;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? TikumColors.accent : colors.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TikumIcon(icon, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: TikumText.body15Medium),
                      const SizedBox(height: 2),
                      Text(
                        description,
                        style: TikumText.body13.copyWith(
                          color: colors.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.surface,
                    border: selected
                        ? Border.all(color: colors.ink, width: 6)
                        : Border.all(color: colors.border, width: 1.5),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A theme as a small screen in its colors ("Same as device": half dark,
/// half light) with its name below.
class _ThemeCard extends StatelessWidget {
  const _ThemeCard({
    super.key,
    required this.theme,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String theme;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  Widget _screen(TikumPalette palette) => ColoredBox(
    color: palette.canvas,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (width, color) in [
            (0.7, palette.ink),
            (0.9, palette.border),
            (0.5, palette.border),
          ])
            FractionallySizedBox(
              widthFactor: width,
              child: Container(
                height: 5,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? TikumColors.accent : colors.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    height: 44,
                    child: switch (theme) {
                      'light' => _screen(TikumPalette.light),
                      'system' => Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: _screen(TikumPalette.dark)),
                          Expanded(child: _screen(TikumPalette.light)),
                        ],
                      ),
                      _ => _screen(TikumPalette.dark),
                    },
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TikumText.body13Medium,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Small / Default / Large / Extra large as one row of "Aa" in growing
/// sizes, the size's name under each.
class _TextSizePicker extends StatelessWidget {
  const _TextSizePicker({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  static const _sizes = [
    ('small', 'Small', 13.0),
    ('default', 'Default', 15.0),
    ('large', 'Large', 17.0),
    ('extra_large', 'Extra large', 19.0),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 44,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: colors.borderStrong),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (size, label, fontSize) in _sizes)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: value == size,
                      label: label,
                      excludeSemantics: true,
                      child: InkWell(
                        key: ValueKey('text-size-$size'),
                        onTap: () => onChanged(size),
                        child: Container(
                          color: value == size ? TikumColors.accent : null,
                          alignment: Alignment.center,
                          child: Text(
                            'Aa',
                            // The sizes show as they are, not scaled again.
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                              fontSize: fontSize,
                              fontWeight: FontWeight.w500,
                              color: value == size
                                  ? TikumColors.onColor
                                  : colors.ink,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        ExcludeSemantics(
          child: Row(
            children: [
              for (final (size, label, _) in _sizes)
                Expanded(
                  child: GestureDetector(
                    onTap: () => onChanged(size),
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: TikumText.body12.copyWith(
                        color: value == size ? colors.ink : colors.inkMuted,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
