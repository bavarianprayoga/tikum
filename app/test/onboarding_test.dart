import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/push.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart'
    show ApiIssue, ApiTransport, TikumApiException;
import 'package:tikum/core/location.dart';
import 'package:tikum/core/models/models.dart' show GeoPoint;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/core/widgets/profile_widgets.dart'
    show TikumSettingsRow, pushNotificationRows;
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/auth/onboarding_screen.dart';
import 'package:tikum/features/home/home_screen.dart';
import 'package:tikum/main.dart';

import 'auth_state_test.dart' show FakeGateway;
import 'test_app.dart';

/// Records the requests on live routes and answers them from the sample
/// backend.
class _RecordingTransport implements ApiTransport {
  _RecordingTransport(this._backend);

  final SampleBackend _backend;
  final calls = <(String, String, Object?)>[];

  /// Thrown by POST /me when set.
  Object? postMeFailure;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) {
    calls.add((method, path, body));
    final failure = postMeFailure;
    if (failure != null && method == 'POST' && path == '/me') throw failure;
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// Records what onboarding's Notifications step passes to
/// [PushService.askPermissionInOnboarding].
class _FakePush implements PushService {
  final asks = <bool>[];

  @override
  Future<void> start({
    required void Function(String location) open,
    required void Function(PushMessage message) show,
  }) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> askPermissionInOnboarding({required bool ask}) async =>
      asks.add(ask);
}

/// Tebet's centre in the sample areas.
const GeoPoint _tebet = (lat: -6.234, lng: 106.853);

Finder _usernameField() => find.descendant(
  of: find.widgetWithText(TikumTextField, 'Username'),
  matching: find.byType(TextField),
);

/// Signed in without a profile, so the app opens on onboarding.
Future<void> _pumpOnboarding(
  WidgetTester tester,
  FakeGateway gateway,
  _RecordingTransport transport, {
  Override? location,
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: fileBackedBackend(), live: transport),
        ),
        authProvider.overrideWith(
          () => AuthNotifier(
            const AuthState(signedIn: true, needsOnboarding: true),
            gateway,
          ),
        ),
        location ?? fixedLocation(),
        ...overrides,
      ],
      child: const TikumApp(),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.byType(OnboardingScreen), findsOneWidget);
}

void main() {
  test('sign-up checks the username and name rules of POST /me', () async {
    final gateway = FakeGateway();
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(
          () => AuthNotifier(const AuthState(), gateway),
        ),
      ],
    );
    addTearDown(container.dispose);
    final auth = container.read(authProvider.notifier);

    for (final bad in ['ab', 'raka-p', '_raka', 'a' * 31]) {
      final errors = await auth.signUp(
        'Raka',
        bad,
        'raka@mail.com',
        'secret12',
        'secret12',
      );
      expect(errors.username, invalidUsernameMessage, reason: bad);
    }
    final errors = await auth.signUp(
      'R' * 51,
      'raka.p',
      'raka@mail.com',
      'secret12',
      'secret12',
    );
    expect(errors.name, nameTooLongMessage);
    expect(gateway.calls, isEmpty);
  });

  testWidgets('a username POST /me refuses opens the Username field', (
    tester,
  ) async {
    final gateway = FakeGateway()..metadataUsername = 'raka-p';
    final transport = _RecordingTransport(fileBackedBackend())
      ..postMeFailure = const TikumApiException(
        400,
        'Some details need fixing.',
        code: 'VALIDATION_FAILED',
        issues: [
          ApiIssue(path: ['username'], code: 'invalid_format'),
        ],
      );
    await _pumpOnboarding(tester, gateway, transport);
    expect(_usernameField(), findsNothing);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(_usernameField(), findsOneWidget);
    expect(find.text('raka-p'), findsOneWidget);
    expect(find.text(invalidUsernameMessage), findsOneWidget);
  });

  testWidgets('a Google sign-up without a username picks one on onboarding '
      '(me.md)', (tester) async {
    tester.view.physicalSize = const Size(1236, 2751);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final gateway = FakeGateway()..metadataUsername = null;
    final transport = _RecordingTransport(fileBackedBackend());

    await tester.pumpWidget(
      ProviderScope(
        retry: tikumRetry,
        overrides: [
          apiProvider.overrideWithValue(
            TikumApi(backend: fileBackedBackend(), live: transport),
          ),
          authProvider.overrideWith(
            () => AuthNotifier(
              const AuthState(signedIn: true, needsOnboarding: true),
              gateway,
            ),
          ),
          fixedLocation(),
        ],
        child: const TikumApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingScreen), findsOneWidget);

    // The Username step comes first, without Skip.
    expect(find.text('Choose a username'), findsOneWidget);
    expect(_usernameField(), findsOneWidget);
    expect(find.text('Skip'), findsNothing);
    expect(find.text('What are you into?'), findsNothing);

    // An empty username stays on the step.
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text(usernameRequiredMessage), findsOneWidget);
    expect(find.text('What are you into?'), findsNothing);

    // So does one that breaks the rule.
    await tester.enterText(_usernameField(), 'd');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text(invalidUsernameMessage), findsOneWidget);

    // Then the interests, which Back leaves for the Username step.
    await tester.enterText(_usernameField(), 'Dita.W');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('What are you into?'), findsOneWidget);
    expect(find.text('Skip'), findsOneWidget);
    expect(_usernameField(), findsNothing);

    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Dita.W'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    // Nothing is sent before the interests' Continue.
    expect(
      transport.calls.where((c) => c.$1 == 'POST' && c.$2 == '/me'),
      isEmpty,
    );
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    final post = transport.calls.singleWhere(
      (c) => c.$1 == 'POST' && c.$2 == '/me',
    );
    expect((post.$3! as Map)['username'], 'dita.w');
  });

  testWidgets('after the interests: home area, notifications and display, '
      'each saved as the step is left', (tester) async {
    final transport = _RecordingTransport(fileBackedBackend());
    await _pumpOnboarding(
      tester,
      FakeGateway()..metadataUsername = 'new.one',
      transport,
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(OnboardingScreen)),
    );
    List<Object?> sent(String method, String path) => [
      for (final (m, p, body) in transport.calls)
        if (m == method && p == path) body,
    ];

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(sent('POST', '/me'), hasLength(1));

    // Location: nothing chosen yet, so Continue does nothing.
    expect(find.text('Where are you?'), findsOneWidget);
    expect(find.bySemanticsLabel('Step 2 of 4'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Where are you?'), findsOneWidget);

    // The second choice opens the search at once.
    await tester.tap(find.text('Set my area myself'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'kebayoran');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('area-31.74.07')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('area-31.74.05')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('picked-area')), findsOneWidget);
    expect(find.text('Kebayoran Lama'), findsOneWidget);
    expect(find.text('Change'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(sent('PATCH', '/me'), [
      {'home_district_code': '31.74.05'},
    ]);

    // Notifications: only the changed toggles are sent.
    expect(find.text('Stay in the loop'), findsOneWidget);
    for (final type in ['recommendations', 'messages']) {
      await tester.ensureVisible(find.byKey(ValueKey('setting-$type')));
      await tester.tap(find.byKey(ValueKey('setting-$type')));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    final put = sent('PUT', '/me/notification-settings').single! as Map;
    expect(
      put['items'],
      unorderedEquals([
        {'type': 'messages', 'is_enabled': false},
        {'type': 'recommendations', 'is_enabled': true},
      ]),
    );

    // Display applies each choice at once.
    expect(find.text('Make it comfortable'), findsOneWidget);
    expect(find.text('Futsal Friday Kickabout'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Light'));
    await tester.pumpAndSettle();
    expect(container.read(themeProvider), 'light');
    await tester.tap(find.bySemanticsLabel('Large'));
    await tester.pumpAndSettle();
    expect(container.read(textSizeProvider), 'large');

    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('live location asks for the permission on its step; Home '
      "doesn't ask", (tester) async {
    final asks = <bool>[];
    final location = currentLocationProvider.overrideWith(
      () => CurrentLocation(({ask = true}) async {
        asks.add(ask);
        return ask ? _tebet : null;
      }),
    );
    await _pumpOnboarding(
      tester,
      FakeGateway()..metadataUsername = 'new.one',
      _RecordingTransport(fileBackedBackend()),
      location: location,
    );
    expect(asks, isEmpty);

    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use my live location'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(asks, [true]);
    expect(find.text('Stay in the loop'), findsOneWidget);

    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(asks, [true]); // Home uses the location read on the step
  });

  testWidgets('skipping the location, Home reads it without asking', (
    tester,
  ) async {
    final asks = <bool>[];
    await _pumpOnboarding(
      tester,
      FakeGateway()..metadataUsername = 'new.one',
      _RecordingTransport(fileBackedBackend()),
      location: currentLocationProvider.overrideWith(
        () => CurrentLocation(({ask = true}) async {
          asks.add(ask);
          return null;
        }),
      ),
    );
    for (var step = 0; step < 4; step++) {
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();
    }
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(asks, [false]);
  });

  group('the notification permission', () {
    Future<_FakePush> openNotifications(WidgetTester tester) async {
      final push = _FakePush();
      await _pumpOnboarding(
        tester,
        FakeGateway()..metadataUsername = 'new.one',
        _RecordingTransport(fileBackedBackend()),
        overrides: [pushServiceProvider.overrideWithValue(push)],
      );
      for (var step = 0; step < 2; step++) {
        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();
      }
      expect(find.text('Stay in the loop'), findsOneWidget);
      return push;
    }

    testWidgets('is asked on Continue', (tester) async {
      final push = await openNotifications(tester);
      expect(
        find.text('Android asks for permission when you continue.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(push.asks, [true]);
    });

    testWidgets('is not asked with every toggle off', (tester) async {
      final push = await openNotifications(tester);
      for (final (type, _, _, _) in pushNotificationRows) {
        final row = find.byKey(ValueKey('setting-$type'));
        if (tester.widget<TikumSettingsRow>(row).toggleValue) {
          await tester.ensureVisible(row);
          await tester.tap(row);
          await tester.pumpAndSettle();
        }
      }
      expect(
        find.text('Android asks for permission when you continue.'),
        findsNothing,
      );
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(push.asks, [false]);
    });

    testWidgets('is not asked on Skip', (tester) async {
      final push = await openNotifications(tester);
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();
      expect(push.asks, [false]);
      expect(find.text('Make it comfortable'), findsOneWidget);
    });
  });

  testWidgets('from the Home banner it is only the interests', (tester) async {
    tester.view.physicalSize = const Size(1236, 2751);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: tikumRetry,
        overrides: [
          apiProvider.overrideWithValue(fileBackedApi()),
          authProvider.overrideWith(
            () => AuthNotifier(const AuthState(signedIn: true)),
          ),
          fixedLocation(),
        ],
        child: const TikumApp(),
      ),
    );
    await tester.pumpAndSettle();
    unawaited(
      GoRouter.of(tester.element(find.byType(HomeScreen))).push('/onboarding'),
    );
    await tester.pumpAndSettle();
    expect(find.text('What are you into?'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Step ')), findsNothing);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Where are you?'), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('a taken username goes back to the Username step', (
    tester,
  ) async {
    final gateway = FakeGateway()..metadataUsername = null;
    final transport = _RecordingTransport(fileBackedBackend())
      ..postMeFailure = const TikumApiException(
        409,
        usernameTakenError,
        code: 'USERNAME_TAKEN',
      );
    await _pumpOnboarding(tester, gateway, transport);

    await tester.enterText(_usernameField(), 'raka');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.text('Choose a username'), findsOneWidget);
    expect(find.text('raka'), findsOneWidget);
    expect(find.text(usernameTakenError), findsOneWidget);
  });
}
