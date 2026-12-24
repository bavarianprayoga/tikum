import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/push.dart' show pushServiceProvider;
import '../../core/auth/auth_redirect.dart' show inAppLink;
import '../../core/auth/auth_state.dart';
import '../../core/models/models.dart' show District;
import '../../core/motion.dart';
import '../../core/page_transitions.dart' show fadeInHomeOnce;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/display_widgets.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/rows.dart';
import 'auth_widgets.dart';

enum _Step { profile, interests, location, notifications, display }

/// 1c Onboarding (app-structure.md § Sign-in and onboarding). Shown after
/// sign-up and whenever the account has no profile yet (redirect), one
/// step per page with dots at the top:
///
/// 1. Name and username. The username follows the name until it's edited.
///    Continue creates the profile with `POST /me`; a taken username comes
///    back with a free one filled in. No Skip, and no Back to it after.
/// 2. Interests, saved with `PATCH /me` when they changed.
/// 3. Location: Allow location access asks for the permission. Without a
///    position (denied, location off) the kecamatan search shows, and
///    Continue saves the pick as the Home area (`PATCH /me`). Pick my area
///    instead opens the search without asking, and Use my location instead
///    goes back. No Skip: distances need one or the other.
/// 4. Notifications: Turn on notifications asks for the permission; a
///    denial shows what the user misses and Continue. Left out when
///    Android allows notifications already (below Android 13).
/// 5. Display, applied on the device as it's tapped. Get started leaves
///    for Home (or the link that led to sign-up).
///
/// From the Home "Choose interests" banner (pushed) it's only the
/// interests, where Continue saves them and goes back.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  /// Whether this is the onboarding of a new account (all the steps), not
  /// the interests from the Home banner.
  late final bool _newAccount = ref.read(authProvider) is NeedsProfile;

  late _Step _step = _newAccount ? _Step.profile : _Step.interests;

  /// Whether the last step change went forward, for the slide direction.
  bool _forward = true;

  bool _saving = false;

  // Profile: the name Google gave, and a username made from it.
  final _name = TextEditingController();
  final _username = TextEditingController();

  /// Set once the user types in the username, which then stops following
  /// the name.
  bool _usernameEdited = false;
  String? _nameError;
  String? _usernameError;

  /// Under the username after `POST /me` filled in its suggestion.
  String? _usernameNote;

  /// Category ids.
  final _selected = <int>{};

  /// The interests the profile has, so an unchanged Continue sends nothing.
  Set<int> _savedInterests = const {};

  /// Set when the location wasn't granted or the user picks an area.
  bool _pickingArea = false;
  bool _locationDenied = false;
  District? _area;
  final _areaSearch = TextEditingController();
  String _areaQuery = '';

  /// Whether the Notifications step was shown, for Back from Display.
  bool _notificationsShown = false;
  bool _notificationsDenied = false;

  @override
  void initState() {
    super.initState();
    if (_newAccount) {
      _name.text = ref.read(authProvider.notifier).onboardingName;
      _username.text = usernameFromName(_name.text);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _areaSearch.dispose();
    super.dispose();
  }

  /// The step Back goes to, or null where there is none.
  _Step? get _previous => switch (_step) {
    _Step.profile || _Step.interests => null,
    _Step.location => _Step.interests,
    _Step.notifications => _Step.location,
    _Step.display => _notificationsShown ? _Step.notifications : _Step.location,
  };

  void _goTo(_Step step) {
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = false;
      _forward = step.index >= _step.index;
      _step = step;
    });
  }

  /// Done with onboarding: on to Home (or where the user came from).
  void _finish() {
    ref.read(authProvider.notifier).finishOnboarding();
    _close();
  }

  /// Pushed from the Home banner: back there. Otherwise on to the link that
  /// led to sign-up (`?from=`, auth_redirect.dart), or Home.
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

  // ------------------------------------------------------------ profile

  void _nameChanged(String name) {
    setState(() {
      _nameError = null;
      if (!_usernameEdited) {
        _username.text = usernameFromName(name);
        _usernameError = _usernameNote = null;
      }
    });
  }

  /// Checks POST /me's rules here, then creates the profile. A taken
  /// username comes back with the API's suggestion in the field.
  Future<void> _createProfile() async {
    final name = _name.text.trim();
    final username = _username.text.trim().replaceFirst('@', '').toLowerCase();
    final nameError = name.isEmpty
        ? nameRequiredMessage
        : name.length > 50
        ? nameTooLongMessage
        : null;
    final usernameError = username.isEmpty
        ? usernameRequiredMessage
        : !isValidUsername(username)
        ? invalidUsernameMessage
        : null;
    if (nameError != null || usernameError != null) {
      setState(() {
        _nameError = nameError;
        _usernameError = usernameError;
        _usernameNote = null;
      });
      return;
    }
    FocusScope.of(context).unfocus();
    // Read before the await: the screen may be gone when the save answers.
    final me = ref.read(meProvider.notifier);
    setState(() => _saving = true);
    try {
      await me.create(username: username, name: name);
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _usernameNote = null;
        final suggestion = e.suggestion;
        if (e.code == 'USERNAME_TAKEN' || e.message == usernameTakenError) {
          if (suggestion == null) {
            _usernameError = usernameTakenMessage;
          } else {
            _username.text = suggestion;
            _usernameEdited = true;
            _usernameNote =
                "@$username is taken, so "
                "we filled in @$suggestion";
          }
        } else if (e.code == 'VALIDATION_FAILED' &&
            e.issues.any((i) => i.path.firstOrNull == 'username')) {
          _usernameError = invalidUsernameMessage;
        } else {
          showTikumToast(context, e.message);
        }
      });
      return;
    }
    if (mounted) _goTo(_Step.interests);
  }

  // ------------------------------------------------------------ interests

  void _skipInterests() => _newAccount ? _goTo(_Step.location) : _close();

  Future<void> _saveInterests() async {
    final selected = {..._selected};
    if (_newAccount && setEquals(selected, _savedInterests)) {
      _goTo(_Step.location);
      return;
    }
    final saved = await _attempt(
      () => ref.read(meProvider.notifier).setInterests(selected.toList()),
    );
    if (!saved || !mounted) return;
    _savedInterests = selected;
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

  /// Asks for the permission and reads the position; without one, the area
  /// search shows.
  Future<void> _allowLocation() async {
    setState(() => _saving = true);
    final point = await ref
        .read(currentLocationProvider.notifier)
        .locate(ask: true);
    if (!mounted) return;
    if (point != null) {
      await _toNotifications();
      return;
    }
    setState(() {
      _saving = false;
      _pickingArea = true;
      _locationDenied = true;
    });
  }

  /// Saves the picked area as the Home area.
  Future<void> _saveArea() async {
    final code = _area!.code;
    final saved = await _attempt(() async {
      if (ref.read(meProvider).value?.homeDistrict?.code == code) return;
      await ref
          .read(settingsActionsProvider)
          .updateProfile(homeDistrictCode: code);
    });
    if (saved && mounted) await _toNotifications();
  }

  // ------------------------------------------------------------ notifications

  /// The Notifications step, or Display when Android already allows
  /// notifications or there's no push here (sample data, web).
  Future<void> _toNotifications() async {
    final push = ref.read(pushServiceProvider);
    final allowed = push == null || await push.notificationsAllowed();
    if (!mounted) return;
    _notificationsShown = !allowed;
    _goTo(allowed ? _Step.display : _Step.notifications);
  }

  Future<void> _turnOnNotifications() async {
    setState(() => _saving = true);
    final granted = await ref
        .read(pushServiceProvider)!
        .askPermissionInOnboarding(ask: true);
    if (!mounted) return;
    if (granted) {
      _goTo(_Step.display);
      return;
    }
    setState(() {
      _saving = false;
      _notificationsDenied = true;
    });
  }

  /// Skip doesn't ask, and push doesn't ask later in this run either.
  Future<void> _skipNotifications() async {
    await ref.read(pushServiceProvider)!.askPermissionInOnboarding(ask: false);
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
      child: TikumStepSwitcher(
        forward: _forward,
        child: KeyedSubtree(
          key: ValueKey(_step),
          child: switch (_step) {
            _Step.profile => _profileStep(context),
            _Step.interests => _interestsStep(context),
            _Step.location => _locationStep(context),
            _Step.notifications => _notificationsStep(context),
            _Step.display => _displayStep(context),
          },
        ),
      ),
    );
  }

  /// A step: Back, the step dots and Skip on top (each when there is one),
  /// a title and subtitle, [children] scrolling, and [button] at the bottom.
  Widget _stepPage(
    BuildContext context, {
    required String title,
    required String subtitle,
    required VoidCallback? onSkip,
    required List<Widget> children,
    required Widget button,
  }) {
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
                        count: _Step.values.length,
                        current: _step.index,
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
                        onTap: _saving ? null : () => _goTo(previous),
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
                  if (onSkip != null)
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
                            padding: TikumInsets.horizontal,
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
                padding: TikumInsets.pageAboveBar,
                children: [
                  Semantics(
                    header: true,
                    child: Text(title, style: TikumText.title24),
                  ),
                  const SizedBox(height: TikumSpace.xs),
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
              padding: TikumInsets.page.copyWith(
                bottom: TikumInsets.bottomGutter(context),
              ),
              child: button,
            ),
          ],
        ),
      ),
    );
  }

  Widget _profileStep(BuildContext context) => _stepPage(
    context,
    title: 'What should we call you?',
    subtitle: 'You can change both later in Edit profile',
    onSkip: null,
    button: TikumButton(
      label: 'Continue',
      onPressed: _saving ? null : _createProfile,
      busy: _saving,
    ),
    children: [
      const SizedBox(height: TikumSpace.xl),
      TikumTextField(
        label: 'Name',
        hint: 'Your full name',
        controller: _name,
        errorText: _nameError,
        textInputAction: TextInputAction.next,
        onChanged: _nameChanged,
      ),
      const SizedBox(height: TikumSpace.lg),
      TikumTextField(
        label: 'Username',
        hint: '@username',
        controller: _username,
        errorText: _usernameError,
        helperText: _usernameNote ?? 'People use it to find and mention you',
        textInputAction: TextInputAction.done,
        onChanged: (_) => setState(() {
          _usernameEdited = true;
          _usernameError = _usernameNote = null;
        }),
      ),
    ],
  );

  Widget _interestsStep(BuildContext context) {
    final categories = ref.watch(categoriesProvider);
    return _stepPage(
      context,
      title: 'What are you into?',
      subtitle: "Pick your interests and we'll suggest sessions",
      onSkip: _skipInterests,
      button: TikumButton(
        label: 'Continue',
        onPressed: _saving ? null : _saveInterests,
        busy: _saving,
      ),
      children: [
        const SizedBox(height: TikumSpace.lg),
        ...categories.when(
          skipLoadingOnReload: true,
          skipError: true,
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
              const SizedBox(height: TikumSpace.sm),
            ],
          ],
          loading: () => const [
            Padding(
              padding: EdgeInsets.all(TikumSpace.xl),
              child: Center(child: CircularProgressIndicator()),
            ),
          ],
          error: (error, _) => [
            TikumLoadError(
              title: "Couldn't load the categories",
              onRetry: () => ref.invalidate(categoriesProvider),
              retrying: categories.isLoading,
              centered: false,
            ),
          ],
        ),
      ],
    );
  }

  Widget _locationStep(BuildContext context) => _stepPage(
    context,
    title: 'Where are you?',
    subtitle: 'We use it to show how far sessions are from you',
    onSkip: null,
    button: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: TikumSpace.sm,
      children: [
        if (_pickingArea)
          TikumButton(
            label: 'Continue',
            onPressed: _saving || _area == null ? null : _saveArea,
            busy: _saving,
          )
        else
          TikumButton(
            label: 'Allow location access',
            onPressed: _saving ? null : _allowLocation,
            busy: _saving,
          ),
        Center(
          child: TikumTextButton(
            label: _pickingArea
                ? 'Use my location instead'
                : 'Pick my area instead',
            onPressed: _saving
                ? null
                : () => setState(() {
                    _pickingArea = !_pickingArea;
                    _locationDenied = false;
                  }),
          ),
        ),
      ],
    ),
    children: [
      if (_pickingArea) ...[
        const SizedBox(height: TikumSpace.xl),
        if (_locationDenied) _note(context, 'Pick your area instead'),
        ..._areaPicker(context),
      ],
    ],
  );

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
      const SizedBox(height: TikumSpace.sm),
      if (districts.hasError && !districts.hasValue)
        TikumLoadError(
          title: "Couldn't load the areas",
          onRetry: () => ref.invalidate(districtsProvider),
          retrying: districts.isLoading,
          centered: false,
        )
      else if (query.isNotEmpty && districts.hasValue && matches.isEmpty)
        _note(context, 'No area matches "${_areaQuery.trim()}"')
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

  Widget _notificationsStep(BuildContext context) => _stepPage(
    context,
    title: 'Session updates and messages',
    subtitle: 'Hear when a session changes or a friend messages you',
    onSkip: _notificationsDenied ? null : _skipNotifications,
    button: _notificationsDenied
        ? TikumButton(label: 'Continue', onPressed: () => _goTo(_Step.display))
        : TikumButton(
            label: 'Turn on notifications',
            onPressed: _saving ? null : _turnOnNotifications,
            busy: _saving,
          ),
    children: [
      if (_notificationsDenied) ...[
        const SizedBox(height: TikumSpace.xl),
        const TikumNotice(
          title: "You won't hear when a session changes",
          tone: TikumTone.neutral,
          icon: TikumIcons.bellOff,
        ),
      ],
    ],
  );

  Widget _displayStep(BuildContext context) {
    final theme = ref.watch(themeProvider);
    final textSize = ref.watch(textSizeProvider);
    final accent = ref.watch(accentProvider);
    return _stepPage(
      context,
      title: 'Display settings',
      subtitle: "You'll see each change as you make it",
      onSkip: _finish,
      button: TikumButton(
        label: 'Get started',
        onPressed: _saving ? null : _finish,
      ),
      children: [
        const SizedBox(height: TikumSpace.xl),
        _fieldLabel(context, 'Theme'),
        const SizedBox(height: TikumSpace.sm),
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
                    onTap: () => spreadTheme(context, ref, value),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: TikumSpace.xl),
        _fieldLabel(context, 'Text size'),
        const SizedBox(height: TikumSpace.sm),
        _TextSizePicker(
          value: textSize,
          onChanged: (v) => ref.read(textSizeProvider.notifier).set(v),
        ),
        const SizedBox(height: TikumSpace.xl),
        _fieldLabel(context, 'Accent colour'),
        const SizedBox(height: TikumSpace.sm),
        _AccentPicker(
          value: accent,
          onChanged: (v) => ref.read(accentProvider.notifier).set(v),
        ),
      ],
    );
  }

  Widget _fieldLabel(BuildContext context, String text) => Text(
    text,
    style: TikumText.body13Medium.copyWith(color: context.colors.inkMuted),
  );
}

/// One dot per onboarding step; the current one is a bar.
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
              duration: TikumMotion.of(context, TikumMotion.medium),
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

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? context.colors.accent : colors.border,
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
                    child: TikumThemePreview(theme: theme),
                  ),
                ),
                const SizedBox(height: TikumSpace.sm),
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
          child: Stack(
            fit: StackFit.expand,
            children: [
              // The accent pill slides under the sizes, as in
              // TikumSegmentedControl.
              AnimatedAlign(
                alignment: Alignment(
                  -1 +
                      2 *
                          _sizes.indexWhere((s) => s.$1 == value) /
                          (_sizes.length - 1),
                  0,
                ),
                duration: TikumMotion.of(context, TikumMotion.medium),
                curve: TikumMotion.standard,
                child: FractionallySizedBox(
                  widthFactor: 1 / _sizes.length,
                  heightFactor: 1,
                  child: ColoredBox(color: colors.accent),
                ),
              ),
              Material(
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
                          onTap: () => onChanged(size),
                          excludeSemantics: true,
                          child: InkWell(
                            key: ValueKey('text-size-$size'),
                            onTap: () => onChanged(size),
                            child: Center(
                              child: AnimatedDefaultTextStyle(
                                duration: TikumMotion.fadeOf(
                                  context,
                                  TikumMotion.short,
                                ),
                                style: DefaultTextStyle.of(context).style
                                    .copyWith(
                                      fontSize: fontSize,
                                      fontWeight: FontWeight.w500,
                                      color: value == size
                                          ? colors.onAccent
                                          : colors.ink,
                                    ),
                                // The sizes show as they are, not scaled again.
                                child: const Text(
                                  'Aa',
                                  textScaler: TextScaler.noScaling,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: TikumSpace.xs),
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

/// The accent presets as a row of swatches in the current mode's tone; the
/// selected one has a check.
class _AccentPicker extends StatelessWidget {
  const _AccentPicker({required this.value, required this.onChanged});

  final TikumAccent value;
  final ValueChanged<TikumAccent> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (final accent in TikumAccent.values)
          Semantics(
            button: true,
            selected: value == accent,
            label: accent.label,
            onTap: () => onChanged(accent),
            excludeSemantics: true,
            child: InkWell(
              key: ValueKey('accent-${accent.name}'),
              onTap: () => onChanged(accent),
              customBorder: const CircleBorder(),
              child: SizedBox.square(
                dimension: 48,
                child: Center(
                  child: TikumAccentSwatch(
                    accent: accent,
                    size: 40,
                    child: value == accent
                        ? TikumIcon(
                            TikumIcons.check,
                            size: 20,
                            color: context.colors.onAccent,
                          )
                        : null,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
