import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart'
    show ApiIssue, ApiTransport, TikumApiException;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/auth/onboarding_screen.dart';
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

Finder _usernameField() => find.descendant(
  of: find.widgetWithText(TikumTextField, 'Username'),
  matching: find.byType(TextField),
);

/// Signed in without a profile, so the app opens on onboarding.
Future<void> _pumpOnboarding(
  WidgetTester tester,
  FakeGateway gateway,
  _RecordingTransport transport,
) async {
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
        fixedLocation(),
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

    // The field is there before the first Continue.
    expect(_usernameField(), findsOneWidget);

    // An empty username isn't sent.
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(
      transport.calls.where((c) => c.$1 == 'POST' && c.$2 == '/me'),
      isEmpty,
    );
    expect(find.byType(OnboardingScreen), findsOneWidget);

    await tester.enterText(_usernameField(), 'dita.w');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    final post = transport.calls.singleWhere(
      (c) => c.$1 == 'POST' && c.$2 == '/me',
    );
    expect((post.$3! as Map)['username'], 'dita.w');
  });
}
