import 'package:flutter/services.dart' show JSONMethodCodec, MethodCall;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/auth/login_screen.dart';
import 'package:tikum/features/auth/onboarding_screen.dart';
import 'package:tikum/features/auth/reset_password_screen.dart';
import 'package:tikum/features/auth/signup_screen.dart';
import 'package:tikum/features/sessions/create_session_screen.dart';
import 'package:tikum/features/sessions/host_routes.dart';
import 'package:tikum/main.dart';

import '../auth_state_test.dart' show FakeGateway;
import '../test_app.dart';

/// Answers every request from the sample backend.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) => _backend.handle(method, path, query: query, body: body);
}

/// The whole app in [auth]; does not settle.
Future<void> _pumpApp(
  WidgetTester tester,
  AuthState auth, {
  FakeGateway? gateway,
  bool reduced = false,
}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  if (reduced) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  final backend = fileBackedBackend();
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: _Transport(backend)),
        ),
        authProvider.overrideWith(
          () => AuthNotifier(auth, gateway ?? FakeGateway()),
        ),
        fixedLocation(),
      ],
      child: const TikumApp(),
    ),
  );
}

/// Signed in without a profile; [username] null = a Google sign-up, which
/// starts on the Username step.
Future<void> _pumpOnboarding(
  WidgetTester tester, {
  String? username,
  bool reduced = false,
}) async {
  await _pumpApp(
    tester,
    const AuthState(signedIn: true, needsOnboarding: true),
    gateway: FakeGateway()..metadataUsername = username,
    reduced: reduced,
  );
  await tester.pumpAndSettle();
  expect(find.byType(OnboardingScreen), findsOneWidget);
}

GoRouter _router(WidgetTester tester, Finder on) =>
    GoRouter.of(tester.element(on));

ModalRoute<Object?> _route(WidgetTester tester, Finder on) =>
    ModalRoute.of(tester.element(on))!;

/// The opacity [finder] is painted with: every fade above it multiplied.
double _opacity(WidgetTester tester, Finder finder) {
  var opacity = 1.0;
  for (final fade in tester.widgetList<FadeTransition>(
    find.ancestor(of: finder, matching: find.byType(FadeTransition)),
  )) {
    opacity *= fade.opacity.value;
  }
  for (final o in tester.widgetList<Opacity>(
    find.ancestor(of: finder, matching: find.byType(Opacity)),
  )) {
    opacity *= o.opacity;
  }
  return opacity;
}

/// Samples [read] over [frames] frames of 16 ms.
Future<List<double>> _sample(
  WidgetTester tester,
  double Function() read, {
  int frames = 40,
}) async {
  final samples = <double>[];
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    samples.add(read());
  }
  return samples;
}

/// Pumps 16 ms frames until [finder] finds something (at most 60).
Future<void> _pumpUntilFound(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(finder, findsWidgets);
}

/// The system Back button, as the platform sends it.
Future<void> _systemBack(WidgetTester tester) async {
  final message = const JSONMethodCodec().encodeMethodCall(
    const MethodCall('popRoute'),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    message,
    (_) {},
  );
}

Finder _usernameField() => find.descendant(
  of: find.widgetWithText(TikumTextField, 'Username'),
  matching: find.byType(TextField),
);

const _usernameTitle = 'Choose a username';
const _interestsTitle = 'What are you into?';

double _left(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text)).dx;

void main() {
  group('Route transitions', () {
    testWidgets('create route slides up', (tester) async {
      await _pumpApp(tester, const AuthState(signedIn: true));
      await tester.pumpAndSettle();
      _router(tester, find.byType(TikumTabBar)).push('/create/new');
      final screen = find.byType(CreateSessionScreen);
      await _pumpUntilFound(tester, screen);
      await tester.pump();

      final page = _route(tester, screen).settings;
      expect(page, isA<CustomTransitionPage<void>>());
      final sheet = page as CustomTransitionPage<void>;
      expect(sheet.transitionDuration, const Duration(milliseconds: 350));
      expect(
        sheet.reverseTransitionDuration,
        const Duration(milliseconds: 250),
      );

      final tops = await _sample(
        tester,
        () => tester.getTopLeft(screen).dy,
        frames: 10,
      );
      await tester.pumpAndSettle();
      final settled = tester.getTopLeft(screen).dy;
      // Part-way, it is below where it ends, and never above.
      expect(tops.any((y) => y > settled + 1), isTrue);
      expect(tops.every((y) => y >= settled - 0.5), isTrue);
    });

    test('the edit route opens like a sheet', () {
      final edit = hostRoutes.whereType<GoRoute>().singleWhere(
        (r) => r.path == '/session/:id/edit',
      );
      expect(edit.pageBuilder, isNotNull);
      expect(edit.builder, isNull);
    });

    testWidgets('auth routes fade through', (tester) async {
      await _pumpApp(tester, const AuthState());
      await tester.pumpAndSettle();
      final login = find.byType(LoginScreen);
      expect(login, findsOneWidget);
      expect(_route(tester, login).settings, isA<CustomTransitionPage<void>>());

      _router(tester, login).go('/signup');
      final signup = find.byType(SignupScreen);
      await _pumpUntilFound(tester, signup);
      final page =
          _route(tester, signup).settings as CustomTransitionPage<void>;
      expect(page.transitionDuration, const Duration(milliseconds: 300));

      final opacities = await _sample(tester, () => _opacity(tester, signup));
      // The new screen waits while the old one goes (90 ms), then fades in.
      expect(opacities.first, 0);
      expect(opacities.any((o) => o > 0 && o < 1), isTrue);
      await tester.pumpAndSettle();
      expect(_opacity(tester, signup), 1);
      expect(login, findsNothing);
    });

    testWidgets('system Back mid-transition leaves no half-faded screen', (
      tester,
    ) async {
      await _pumpApp(tester, const AuthState());
      await tester.pumpAndSettle();
      final login = find.byType(LoginScreen);
      _router(tester, login).push('/reset-password');
      await _pumpUntilFound(tester, find.byType(ResetPasswordScreen));
      await tester.pump(const Duration(milliseconds: 150));

      await _systemBack(tester);
      await tester.pumpAndSettle();
      expect(find.byType(ResetPasswordScreen), findsNothing);
      expect(_opacity(tester, login), 1);
    });

    testWidgets('onboarding Next slides left, Back slides right', (
      tester,
    ) async {
      await _pumpOnboarding(tester);
      expect(
        _route(tester, find.byType(OnboardingScreen)).settings,
        isA<CustomTransitionPage<void>>(),
      );

      await tester.enterText(_usernameField(), 'dita.w');
      await tester.tap(find.text('Continue'));
      await tester.pump();
      final forward = await _sample(
        tester,
        () => _left(tester, _interestsTitle),
        frames: 8,
      );
      await tester.pumpAndSettle();
      expect(find.text(_usernameTitle), findsNothing);
      final interestsLeft = _left(tester, _interestsTitle);
      // Comes in from the right.
      expect(forward.any((x) => x > interestsLeft + 1), isTrue);
      expect(forward.every((x) => x >= interestsLeft - 0.5), isTrue);

      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pump();
      final back = await _sample(
        tester,
        () => _left(tester, _usernameTitle),
        frames: 8,
      );
      await tester.pumpAndSettle();
      expect(find.text(_interestsTitle), findsNothing);
      final usernameLeft = _left(tester, _usernameTitle);
      // Comes back in from the left.
      expect(back.any((x) => x < usernameLeft - 1), isTrue);
      expect(back.every((x) => x <= usernameLeft + 0.5), isTrue);
      expect(_opacity(tester, find.text(_usernameTitle)), 1);
    });

    testWidgets('system Back mid-step leaves no half-faded step', (
      tester,
    ) async {
      await _pumpOnboarding(tester);
      final startLeft = _left(tester, _usernameTitle);
      await tester.enterText(_usernameField(), 'dita.w');
      await tester.tap(find.text('Continue'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(_interestsTitle), findsOneWidget);

      await _systemBack(tester);
      await tester.pumpAndSettle();
      expect(find.byType(OnboardingScreen), findsOneWidget);
      expect(find.text(_interestsTitle), findsNothing);
      expect(_opacity(tester, find.text(_usernameTitle)), 1);
      expect(_left(tester, _usernameTitle), moreOrLessEquals(startLeft));
    });

    testWidgets('onboarding → Home fades once', (tester) async {
      await _pumpOnboarding(tester, username: 'raka.p');
      expect(find.text(_interestsTitle), findsOneWidget);

      // Past location and notifications to the last step's Get started.
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      for (var step = 0; step < 2; step++) {
        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Get started'));
      final tabBar = find.byType(TikumTabBar);
      await _pumpUntilFound(tester, tabBar);
      final shell = _route(tester, tabBar);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 330));
      // A 450 ms fade: still running where the 300 ms fade-through would
      // have ended.
      expect(shell.animation!.status, AnimationStatus.forward);
      expect(shell.animation!.value, lessThan(1));

      await tester.pumpAndSettle();
      expect(shell.animation!.value, 1);
      expect(find.byType(OnboardingScreen), findsNothing);
      expect(_opacity(tester, tabBar), 1);
    });

    testWidgets('a launch shows Home without a fade', (tester) async {
      await _pumpApp(tester, const AuthState(signedIn: true));
      await tester.pump();
      final shell = _route(tester, find.byType(TikumTabBar));
      expect(shell.animation!.status, AnimationStatus.completed);
      expect(_opacity(tester, find.byType(TikumTabBar)), 1);
      await tester.pumpAndSettle();
    });

    testWidgets('reduced motion: auth routes switch at once', (tester) async {
      await _pumpApp(tester, const AuthState(), reduced: true);
      await tester.pumpAndSettle();
      final login = find.byType(LoginScreen);
      _router(tester, login).go('/signup');
      final signup = find.byType(SignupScreen);
      await _pumpUntilFound(tester, signup);
      await tester.pump();
      final page =
          _route(tester, signup).settings as CustomTransitionPage<void>;
      expect(page.transitionDuration, Duration.zero);
      expect(page.reverseTransitionDuration, Duration.zero);
      expect(_opacity(tester, signup), 1);
      await tester.pumpAndSettle();
    });

    testWidgets('reduced motion: create opens at once', (tester) async {
      await _pumpApp(tester, const AuthState(signedIn: true), reduced: true);
      await tester.pumpAndSettle();
      _router(tester, find.byType(TikumTabBar)).push('/create/new');
      final screen = find.byType(CreateSessionScreen);
      await _pumpUntilFound(tester, screen);
      await tester.pump();
      final page =
          _route(tester, screen).settings as CustomTransitionPage<void>;
      expect(page.transitionDuration, Duration.zero);
      expect(page.reverseTransitionDuration, Duration.zero);
      expect(_opacity(tester, screen), 1);
      await tester.pumpAndSettle();
    });

    testWidgets('reduced motion: onboarding steps switch at once', (
      tester,
    ) async {
      await _pumpOnboarding(tester, reduced: true);
      await tester.enterText(_usernameField(), 'dita.w');
      await tester.tap(find.text('Continue'));
      await tester.pump();
      await tester.pump();
      expect(find.text(_usernameTitle), findsNothing);
      expect(_opacity(tester, find.text(_interestsTitle)), 1);
      await tester.pumpAndSettle();
    });
  });
}
