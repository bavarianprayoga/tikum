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
import 'package:tikum/core/theme.dart' show TikumAccent;
import 'package:tikum/core/widgets/inputs.dart';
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

  /// GET /areas/districts gets no answer.
  bool areasFail = false;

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
    if (areasFail && path == '/areas/districts') {
      throw const TikumApiException(0, connectionErrorMessage);
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// Records what onboarding's Notifications step passes to
/// [PushService.askPermissionInOnboarding]; Android answers [granted].
class _FakePush implements PushService {
  _FakePush({this.allowed = false, this.granted = true});

  /// Whether notifications are allowed already (below Android 13).
  final bool allowed;
  final bool granted;
  final asks = <bool>[];

  @override
  Future<void> start({
    required void Function(String location) open,
    required void Function(PushMessage message) show,
  }) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<bool> notificationsAllowed() async => allowed;

  @override
  Future<bool> askPermissionInOnboarding({required bool ask}) async {
    asks.add(ask);
    return ask && granted;
  }
}

/// Tebet's centre in the sample areas.
const GeoPoint _tebet = (lat: -6.234, lng: 106.853);

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(TikumTextField, label),
  matching: find.byType(TextField),
);

String _text(WidgetTester tester, String label) =>
    tester.widget<TextField>(_field(label)).controller!.text;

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
  testWidgets('the username follows the name until it is edited, and '
      'Continue checks both and creates the profile (me.md)', (tester) async {
    final transport = _RecordingTransport(fileBackedBackend());
    await _pumpOnboarding(tester, FakeGateway(), transport);

    // Google's name is filled in, with a username from it; no Skip.
    expect(find.text('What should we call you?'), findsOneWidget);
    expect(find.bySemanticsLabel('Step 1 of 5'), findsOneWidget);
    expect(find.text('Skip'), findsNothing);
    expect(_text(tester, 'Name'), 'Dita');
    expect(_text(tester, 'Username'), 'dita');

    await tester.enterText(_field('Name'), 'Dita Wulandari');
    expect(_text(tester, 'Username'), 'ditawulandari');

    await tester.enterText(_field('Name'), '');
    await tester.enterText(_field('Username'), 'd');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text(nameRequiredMessage), findsOneWidget);
    expect(find.text(invalidUsernameMessage), findsOneWidget);

    // An edited username stays as it is.
    await tester.enterText(_field('Username'), '@Dita.New');
    await tester.enterText(_field('Name'), 'Dita W');
    expect(_text(tester, 'Username'), '@Dita.New');
    expect(
      transport.calls.where((c) => c.$1 == 'POST' && c.$2 == '/me'),
      isEmpty,
    );

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    final post = transport.calls.singleWhere(
      (c) => c.$1 == 'POST' && c.$2 == '/me',
    );
    expect(post.$3, containsPair('username', 'dita.new'));
    expect(post.$3, containsPair('name', 'Dita W'));

    // The profile exists: no Back to it.
    expect(find.text('What are you into?'), findsOneWidget);
    expect(find.bySemanticsLabel('Back'), findsNothing);
  });

  testWidgets('a taken username comes back with a free one filled in', (
    tester,
  ) async {
    final transport = _RecordingTransport(fileBackedBackend())
      ..postMeFailure = const TikumApiException(
        409,
        usernameTakenError,
        code: 'USERNAME_TAKEN',
        suggestion: 'dita27',
      );
    await _pumpOnboarding(tester, FakeGateway(), transport);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('What should we call you?'), findsOneWidget);
    expect(_text(tester, 'Username'), 'dita27');
    expect(
      find.text("@dita is taken, so we filled in @dita27"),
      findsOneWidget,
    );

    // It no longer follows the name.
    await tester.enterText(_field('Name'), 'Dita W');
    expect(_text(tester, 'Username'), 'dita27');

    transport.postMeFailure = null;
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    final post = transport.calls.lastWhere(
      (c) => c.$1 == 'POST' && c.$2 == '/me',
    );
    expect(post.$3, containsPair('username', 'dita27'));
    expect(find.text('What are you into?'), findsOneWidget);
  });

  // POST /me got through but its answer was lost: every retry then gets
  // PROFILE_EXISTS, and this step has no Skip.
  testWidgets('a profile that already exists goes on to the interests', (
    tester,
  ) async {
    final transport = _RecordingTransport(fileBackedBackend())
      ..postMeFailure = const TikumApiException(
        409,
        'Your profile is already set up',
        code: 'PROFILE_EXISTS',
      );
    await _pumpOnboarding(tester, FakeGateway(), transport);

    await tester.enterText(_field('Name'), 'Dita W');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('What are you into?'), findsOneWidget);
    expect(transport.calls.singleWhere((c) => c.$1 == 'PATCH').$3, {
      'username': 'ditaw',
      'name': 'Dita W',
    });
  });

  testWidgets('a username POST /me refuses shows on the Username field', (
    tester,
  ) async {
    final transport = _RecordingTransport(fileBackedBackend())
      ..postMeFailure = const TikumApiException(
        400,
        'Some details need fixing.',
        code: 'VALIDATION_FAILED',
        issues: [
          ApiIssue(path: ['username'], code: 'invalid_format'),
        ],
      );
    await _pumpOnboarding(tester, FakeGateway(), transport);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('What should we call you?'), findsOneWidget);
    expect(find.text(invalidUsernameMessage), findsOneWidget);
  });

  testWidgets('interests, the picked area and display, each saved as the '
      'step is left', (tester) async {
    final transport = _RecordingTransport(fileBackedBackend());
    await _pumpOnboarding(tester, FakeGateway(), transport);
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

    // No interests picked on a new profile: nothing to send.
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(sent('PATCH', '/me'), isEmpty);

    // Location: no Skip; the area can be picked without asking.
    expect(find.text('Where are you?'), findsOneWidget);
    expect(find.text('Skip'), findsNothing);
    await tester.tap(find.text('Pick my area instead'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'kebayoran');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('area-31.74.07')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('area-31.74.05')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('picked-area')), findsOneWidget);
    expect(find.text('Kebayoran Lama'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(sent('PATCH', '/me'), [
      {'home_district_code': '31.74.05'},
    ]);

    // No push here (sample data, web): straight to Display, which applies
    // each choice at once.
    expect(find.text('Display settings'), findsOneWidget);
    expect(find.bySemanticsLabel('Step 5 of 5'), findsOneWidget);
    // As an assistive tool taps it: excludeSemantics drops the InkWell's own.
    tester.semantics.tap(find.semantics.byLabel('Light'));
    await tester.pumpAndSettle();
    expect(container.read(themeProvider), 'light');
    await tester.tap(find.bySemanticsLabel('Large'));
    await tester.pumpAndSettle();
    expect(container.read(textSizeProvider), 'large');
    await tester.ensureVisible(find.bySemanticsLabel('Pink'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Pink'));
    await tester.pumpAndSettle();
    expect(container.read(accentProvider), TikumAccent.pink);

    // Back goes to the location, Continue there sends the same area again
    // as nothing.
    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(sent('PATCH', '/me'), hasLength(1));

    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('Allow location access asks for the permission; Home '
      "doesn't ask again", (tester) async {
    final asks = <bool>[];
    await _pumpOnboarding(
      tester,
      FakeGateway(),
      _RecordingTransport(fileBackedBackend()),
      location: currentLocationProvider.overrideWith(
        () => CurrentLocation(({ask = true}) async {
          asks.add(ask);
          return ask ? _tebet : null;
        }),
      ),
    );
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    expect(asks, isEmpty);

    await tester.tap(find.text('Allow location access'));
    await tester.pumpAndSettle();
    expect(asks, [true]);
    expect(find.text('Display settings'), findsOneWidget);

    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(asks, [true]); // Home uses the location read on the step
  });

  testWidgets('a denied location shows the area search', (tester) async {
    final transport = _RecordingTransport(fileBackedBackend());
    await _pumpOnboarding(tester, FakeGateway(), transport);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Allow location access'));
    await tester.pumpAndSettle();
    expect(find.text('Pick your area instead'), findsOneWidget);
    expect(find.text('Allow location access'), findsNothing);

    // Continue waits for an area.
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Where are you?'), findsOneWidget);
    expect(transport.calls.where((c) => c.$1 == 'PATCH'), isEmpty);
  });

  // Without a location and without the areas there was nothing left to press.
  testWidgets('denied and no areas: Try again loads them, and the location '
      'can be asked again', (tester) async {
    final transport = _RecordingTransport(fileBackedBackend())
      ..areasFail = true;
    await _pumpOnboarding(tester, FakeGateway(), transport);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allow location access'));
    // Past the automatic retries.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't load the areas"), findsOneWidget);

    await tester.tap(find.text('Use my location instead'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allow location access'));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't load the areas"), findsOneWidget);

    transport.areasFail = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'kebayoran');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('area-31.74.05')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Display settings'), findsOneWidget);
  });

  group('the notification permission', () {
    /// Through the location with an allowed one, to Notifications.
    Future<void> toNotifications(WidgetTester tester, _FakePush push) async {
      await _pumpOnboarding(
        tester,
        FakeGateway(),
        _RecordingTransport(fileBackedBackend()),
        location: fixedLocation(_tebet),
        overrides: [pushServiceProvider.overrideWithValue(push)],
      );
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Allow location access'));
      await tester.pumpAndSettle();
    }

    testWidgets('granted goes on to Display', (tester) async {
      final push = _FakePush();
      await toNotifications(tester, push);
      expect(find.bySemanticsLabel('Step 4 of 5'), findsOneWidget);
      await tester.tap(find.text('Turn on notifications'));
      await tester.pumpAndSettle();
      expect(push.asks, [true]);
      expect(find.text('Display settings'), findsOneWidget);

      // Back from Display returns to it.
      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Session updates and messages'), findsOneWidget);
    });

    testWidgets('denied warns, then Continue', (tester) async {
      final push = _FakePush(granted: false);
      await toNotifications(tester, push);
      await tester.tap(find.text('Turn on notifications'));
      await tester.pumpAndSettle();
      expect(push.asks, [true]);
      expect(find.text("You won't hear when a session changes"), findsOne);
      expect(find.text('Skip'), findsNothing);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Display settings'), findsOneWidget);
    });

    testWidgets('is not asked on Skip', (tester) async {
      final push = _FakePush();
      await toNotifications(tester, push);
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();
      expect(push.asks, [false]);
      expect(find.text('Display settings'), findsOneWidget);
    });

    testWidgets('is left out when Android allows them already', (tester) async {
      final push = _FakePush(allowed: true);
      await toNotifications(tester, push);
      expect(push.asks, isEmpty);
      expect(find.text('Display settings'), findsOneWidget);

      // Back from Display skips it too.
      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Where are you?'), findsOneWidget);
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
}
