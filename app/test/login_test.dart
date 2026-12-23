import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/auth/onboarding_screen.dart';
import 'package:tikum/features/auth/password_field.dart';
import 'package:tikum/main.dart';

import 'auth_state_test.dart' show FakeGateway;
import 'test_app.dart';

/// The app signed out, on an email that has no account yet.
Future<void> _pump(WidgetTester tester, FakeGateway gateway) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(fileBackedApi()),
        authProvider.overrideWith(
          () => AuthNotifier(const AuthState(), gateway),
        ),
        fixedLocation(),
      ],
      child: const TikumApp(),
    ),
  );
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), 'new@example.com');
}

Future<void> _continue(WidgetTester tester) async {
  await tester.tap(find.text('Continue'));
  await tester.pumpAndSettle();
}

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(TikumPasswordField, label),
  matching: find.byType(TextField),
);

void main() {
  // A second sign-up within a minute is rate limited, so Back from the code
  // step left no way to type the code.
  testWidgets('the same email returns to the code that was sent', (
    tester,
  ) async {
    final gateway = FakeGateway()..sessionOnSignUp = false;
    await _pump(tester, gateway);
    await _continue(tester);
    await tester.enterText(_field('Password'), 'secret12');
    await tester.enterText(_field('Confirm password'), 'secret12');
    await _continue(tester);
    expect(find.text('Check your email'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Check your email'), findsNothing);
    await _continue(tester);
    expect(find.text('Check your email'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(gateway.calls, [
      'signUp new@example.com',
      'verify new@example.com 123456',
      'setPassword',
    ]);
    expect(find.byType(OnboardingScreen), findsOneWidget);
  });

  testWidgets('a sign-up password error goes once the password changes', (
    tester,
  ) async {
    await _pump(tester, FakeGateway());
    await _continue(tester);
    await tester.enterText(_field('Password'), 'short');
    await _continue(tester);
    expect(find.text(weakPasswordMessage), findsOneWidget);
    expect(find.text(passwordMismatchMessage), findsOneWidget);

    await tester.enterText(_field('Password'), 'shorter1');
    await tester.pumpAndSettle();
    expect(find.text(weakPasswordMessage), findsNothing);
    expect(find.text(passwordMismatchMessage), findsNothing);
  });

  // excludeSemantics drops the tap of the InkWell inside.
  testWidgets('Show password and Google sign-in have a tap action for '
      'assistive tools', (tester) async {
    final gateway = FakeGateway();
    await _pump(tester, gateway);
    await _continue(tester);
    tester.semantics.tap(find.semantics.byLabel('Show password').first);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Hide password'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    tester.semantics.tap(find.semantics.byLabel('Sign in with Google'));
    await tester.pumpAndSettle();
    expect(gateway.calls, ['google']);
  });
}
