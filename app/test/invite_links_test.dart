import 'dart:async' show unawaited;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/copy_feedback.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/router.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/auth/onboarding_screen.dart';
import 'package:tikum/features/home/home_screen.dart';
import 'package:tikum/features/sessions/session_detail_screen.dart';
import 'package:tikum/main.dart';

import 'auth_state_test.dart' show FakeGateway;
import 'test_app.dart';

void main() {
  test('an invite deep link opened signed out comes back after login', () {
    final login = authRedirect(
      const AuthState(),
      Uri.parse('https://api.example.ts.net/s/s17'),
    );
    expect(login, '/login?from=%2Fs%2Fs17');
    expect(
      authRedirect(const AuthState(signedIn: true), Uri.parse(login!)),
      '/s/s17',
    );
  });

  test('signing up from a link keeps it through onboarding', () {
    const newAccount = AuthState(signedIn: true, needsOnboarding: true);
    // A new account on Login (email or Google), and a link opened before
    // onboarding.
    expect(
      authRedirect(newAccount, Uri.parse('/login?from=%2Fs%2Fs17')),
      '/onboarding?from=%2Fs%2Fs17',
    );
    expect(
      authRedirect(newAccount, Uri.parse('/s/s17')),
      '/onboarding?from=%2Fs%2Fs17',
    );
    expect(authRedirect(newAccount, Uri.parse('/home')), '/onboarding');
    expect(
      authRedirect(newAccount, Uri.parse('/onboarding?from=%2Fs%2Fs17')),
      isNull,
    );
  });

  testWidgets('signing up on Login keeps the link for onboarding', (
    tester,
  ) async {
    await pumpTikumApp(tester, signedIn: false);
    _router(tester).go('/login?from=%2Fs%2Fs19');
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(EditableText), 'new@mail.com');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Create a password'), findsWidgets);
    expect(_location(tester), '/login?from=%2Fs%2Fs19');

    await tester.enterText(find.byType(EditableText).at(0), 'secret123');
    await tester.enterText(find.byType(EditableText).at(1), 'secret123');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingScreen), findsOneWidget);
    expect(_location(tester), '/onboarding?from=%2Fs%2Fs19');
  });

  testWidgets('onboarding from a link ends on the session, with Home under', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1236, 2751);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: tikumRetry,
        overrides: [
          apiProvider.overrideWithValue(fileBackedApi()),
          authProvider.overrideWith(
            () => AuthNotifier(
              const AuthState(signedIn: true, needsOnboarding: true),
              // A name whose username the sample data doesn't have yet.
              FakeGateway()..metadataName = 'Link Newcomer',
            ),
          ),
          fixedLocation(),
        ],
        child: const TikumApp(),
      ),
    );
    await tester.pumpAndSettle();
    _router(tester).go('/s/s19');
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingScreen), findsOneWidget);
    expect(_location(tester), '/onboarding?from=%2Fs%2Fs19');

    // Name, interests, the area (no push here, so no notifications) and
    // display.
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pick my area instead'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'kebayoran');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('area-31.74.05')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();

    expect(find.byType(SessionDetailScreen), findsOneWidget);
    expect(find.text('Coffee Cupping'), findsWidgets);

    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('/s/<id> opens the session, and its host can cancel it', (
    tester,
  ) async {
    await pumpTikumApp(tester);
    GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/s/s19');
    await tester.pumpAndSettle();

    expect(find.text('Your session'), findsOneWidget);
    expect(find.text('Coffee Cupping'), findsWidgets);

    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is TikumIcon && w.icon == TikumIcons.more,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Add to calendar'), findsOneWidget);
    expect(find.text('Share link'), findsOneWidget);
    expect(find.text('Copy link'), findsOneWidget);

    // s19 is a normal upcoming session: the only Cancel is in the sheet.
    await tester.tap(find.text('Cancel session'));
    await tester.pumpAndSettle();
    expect(find.text('Cancel Coffee Cupping?'), findsOneWidget);
  });

  testWidgets('Invite friends keeps Copy link and Copied in the bottom bar', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    String? copied;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await pumpTikumApp(tester);
    _router(tester).go('/session/s19/invite');
    await tester.pumpAndSettle();
    final copy = find.widgetWithText(TikumActionBar, 'Copy link');
    expect(copy, findsOneWidget);
    await tester.tap(find.text('Copy link'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(copied, contains('/s/s19'));
    expect(find.widgetWithText(TikumActionBar, 'Copied'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(copy, findsOneWidget);
  });

  group('"Link copied" shows only below Android 13', () {
    Future<void> copyLink(WidgetTester tester, int? sdkInt) async {
      resetSystemConfirmsCopy();
      addTearDown(resetSystemConfirmsCopy);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => null, // Clipboard.setData
      );
      messenger.setMockMethodCallHandler(
        deviceChannel,
        sdkInt == null ? null : (call) async => sdkInt,
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        messenger.setMockMethodCallHandler(deviceChannel, null);
      });

      await pumpTikumApp(tester);
      _router(tester).go('/s/s19');
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is TikumIcon && w.icon == TikumIcons.more,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy link'));
      await tester.pump();
      // Past the version lookup's timeout, inside the toast's 4 s.
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('Android 12 (API 32) shows it', (tester) async {
      await copyLink(tester, 32);
      expect(find.text('Link copied'), findsOneWidget);
    });

    testWidgets('Android 13 (API 33) confirms the copy itself', (tester) async {
      await copyLink(tester, 33);
      expect(find.text('Link copied'), findsNothing);
    });

    testWidgets('an unknown version shows it', (tester) async {
      await copyLink(tester, null);
      expect(find.text('Link copied'), findsOneWidget);
    });
  });

  group('back from a session opened by a link goes Home', () {
    testWidgets('with the header back arrow', (tester) async {
      await pumpTikumApp(tester);
      _router(tester).go('/s/s19');
      await tester.pumpAndSettle();
      expect(find.byType(SessionDetailScreen), findsOneWidget);
      expect(find.byType(HomeScreen), findsNothing);

      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();

      expect(find.byType(SessionDetailScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
    });

    testWidgets('with the system back, which no longer closes the app', (
      tester,
    ) async {
      await pumpTikumApp(tester);
      _router(tester).go('/s/s19');
      await tester.pumpAndSettle();

      // false = nothing handled it, so Android would close the activity.
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();

      expect(find.byType(SessionDetailScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
    });

    testWidgets('a session pushed over Home still just pops', (tester) async {
      await pumpTikumApp(tester);
      final router = _router(tester)..go('/home');
      await tester.pumpAndSettle();
      unawaited(router.push('/session/s19'));
      await tester.pumpAndSettle();
      expect(find.byType(SessionDetailScreen), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();

      expect(find.byType(SessionDetailScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(router.canPop(), isFalse);
    });
  });
}

GoRouter _router(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Scaffold).first));

String _location(WidgetTester tester) =>
    _router(tester).routerDelegate.currentConfiguration.uri.toString();
