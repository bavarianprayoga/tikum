import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart'
    show ApiIssue, ApiTransport, TikumApiException;
import 'package:tikum/core/providers.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/sessions/create_session_screen.dart';
import 'package:tikum/features/sessions/create_widgets.dart';
import 'package:tikum/main.dart';

import 'test_app.dart';

/// Answers from the sample backend, but refuses POST /sessions with a
/// `400 VALIDATION_FAILED` on `address` (conventions.md § Errors).
class _RefusingTransport implements ApiTransport {
  _RefusingTransport(this._backend);

  final SampleBackend _backend;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) {
    if (method == 'POST' && path == '/sessions') {
      throw const TikumApiException(
        400,
        'Some details need fixing.',
        code: 'VALIDATION_FAILED',
        issues: [
          ApiIssue(path: ['address'], code: 'too_big'),
        ],
      );
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

void main() {
  // architecture.md § API client: VALIDATION_FAILED maps issues[].path to
  // form fields.
  testWidgets('an API issue on address shows under the Location field', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1236, 2751);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final backend = fileBackedBackend();
    await tester.pumpWidget(
      ProviderScope(
        retry: tikumRetry,
        overrides: [
          apiProvider.overrideWithValue(
            TikumApi(backend: backend, live: _RefusingTransport(backend)),
          ),
          authProvider.overrideWith(
            () => AuthNotifier(const AuthState(signedIn: true)),
          ),
          fixedLocation(),
        ],
        child: const TikumApp(),
      ),
    );
    await tester.pumpAndSettle();
    // Host again of s1 fills every field the form checks.
    GoRouter.of(tester.element(find.byType(Scaffold).first))
        .go('/create/new?hostAgain=s1');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Create session').last);
    await tester.pumpAndSettle();

    final location = find.widgetWithText(SessionPickerField, 'Location *');
    expect(location, findsOneWidget);
    expect(
      find.descendant(of: location, matching: find.text(apiFieldError)),
      findsOneWidget,
    );
  });
}
