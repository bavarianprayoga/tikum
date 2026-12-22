import 'package:flutter/services.dart' show JSONMethodCodec, MethodCall;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/auth/login_screen.dart';
import 'package:tikum/features/auth/onboarding_screen.dart';
import 'package:tikum/features/auth/reset_password_screen.dart';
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
}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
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

/// Signed in without a profile, past the name page (which creates it) on
/// the interests.
Future<void> _pumpOnboarding(WidgetTester tester) async {
  await _pumpApp(
    tester,
    const AuthState(signedIn: true, needsOnboarding: true),
    gateway: FakeGateway(),
  );
  await tester.pumpAndSettle();
  expect(find.byType(OnboardingScreen), findsOneWidget);
  await tester.tap(find.text('Continue'));
  await tester.pumpAndSettle();
  expect(find.text(_interestsTitle), findsOneWidget);
}

GoRouter _router(WidgetTester tester, Finder on) =>
    GoRouter.of(tester.element(on));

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

const _interestsTitle = 'What are you into?';
const _locationTitle = 'Where are you?';

double _left(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text)).dx;

void main() {
  group('Route transitions', () {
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

    testWidgets('system Back mid-step leaves no half-faded step', (
      tester,
    ) async {
      await _pumpOnboarding(tester);
      final startLeft = _left(tester, _interestsTitle);
      await tester.tap(find.text('Continue'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(_locationTitle), findsOneWidget);

      await _systemBack(tester);
      await tester.pumpAndSettle();
      expect(find.byType(OnboardingScreen), findsOneWidget);
      expect(find.text(_locationTitle), findsNothing);
      expect(_opacity(tester, find.text(_interestsTitle)), 1);
      expect(_left(tester, _interestsTitle), moreOrLessEquals(startLeft));
    });
  });
}
