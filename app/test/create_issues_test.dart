import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart'
    show ApiIssue, ApiTransport, TikumApiException;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/buttons.dart' show TikumButton;
import 'package:tikum/core/widgets/inputs.dart' show TikumTextField;
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/sessions/create_session_screen.dart';
import 'package:tikum/features/sessions/create_widgets.dart';
import 'package:tikum/main.dart';

import 'test_app.dart';

/// Answers from the sample backend and records the POST /sessions bodies.
/// With [refuse] it refuses them with a `400 VALIDATION_FAILED` on that
/// field (conventions.md § Errors). With [hold] it answers them once
/// [hold] completes.
class _Transport implements ApiTransport {
  _Transport(this._backend, {this.refuse, this.hold});

  final SampleBackend _backend;
  final String? refuse;
  final Completer<void>? hold;
  final posts = <Object?>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) {
    if (method == 'POST' && path == '/sessions') {
      posts.add(body);
      if (refuse case final field?) {
        throw TikumApiException(
          400,
          'Some details need fixing.',
          code: 'VALIDATION_FAILED',
          issues: [
            ApiIssue(path: [field], code: 'too_big'),
          ],
        );
      }
      if (hold case final hold?) {
        return hold.future.then(
          (_) => _backend.handle(method, path, query: query, body: body),
        );
      }
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// Opens [location] signed in, answered by [transport].
Future<void> _open(
  WidgetTester tester,
  String location,
  _Transport Function(SampleBackend backend) transport,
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
          TikumApi(backend: backend, live: transport(backend)),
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
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go(location);
  await tester.pumpAndSettle();
}

/// Types [text] into the form's field labelled [label].
Future<void> _type(WidgetTester tester, String label, String text) async {
  final field = find.descendant(
    of: find.widgetWithText(TikumTextField, label),
    matching: find.byType(TextField),
  );
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  await tester.pumpAndSettle();
}

/// Close, then Save as draft in "Leave without creating?".
Future<void> _saveDraft(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel('Close'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Save as draft'));
  await tester.pump();
}

void main() {
  // architecture.md § API client: VALIDATION_FAILED maps issues[].path to
  // form fields.
  testWidgets('an API issue on address shows under the Location field', (
    tester,
  ) async {
    // Host again of s1 fills every field the form checks.
    await _open(
      tester,
      '/create/new?hostAgain=s1',
      (backend) => _Transport(backend, refuse: 'address'),
    );

    await tester.tap(find.text('Create session').last);
    await tester.pumpAndSettle();

    final location = find.widgetWithText(SessionPickerField, 'Location');
    expect(location, findsOneWidget);
    expect(
      find.descendant(of: location, matching: find.text(apiFieldError)),
      findsOneWidget,
    );
  });

  // Publishing can take seconds (POST, then the cover's upload and PATCH):
  // the button shows it working instead of looking disabled.
  testWidgets('Create session shows a spinner until the session exists', (
    tester,
  ) async {
    final hold = Completer<void>();
    await _open(
      tester,
      '/create/new?hostAgain=s1',
      (backend) => _Transport(backend, hold: hold),
    );

    await tester.tap(find.text('Create session').last);
    await tester.pump();

    expect(
      find.descendant(
        of: find.widgetWithText(TikumButton, 'Create session'),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );

    hold.complete();
    await tester.pumpAndSettle();
    expect(find.byType(CreateSessionScreen), findsNothing);
  });

  // app-structure.md § Drafts: the API checks a draft's lengths and numbers
  // too, so Save as draft checks them first and stays on the form.
  group('Save as draft', () {
    testWidgets('marks a minimum over the maximum and saves nothing', (
      tester,
    ) async {
      late _Transport transport;
      await _open(
        tester,
        '/create/new',
        (backend) => transport = _Transport(backend),
      );
      await _type(tester, 'Min participants', '10');
      await _type(tester, 'Max participants', '5');

      await _saveDraft(tester);
      await tester.pumpAndSettle();

      expect(transport.posts, isEmpty);
      expect(find.text('Leave without creating?'), findsNothing);
      expect(
        find.text("The minimum can't be more than the maximum."),
        findsOneWidget,
      );
      expect(
        find.text('Some details need fixing. Check them and try again.'),
        findsOneWidget,
      );
    });

    testWidgets('marks a name over 80 characters', (tester) async {
      late _Transport transport;
      await _open(
        tester,
        '/create/new',
        (backend) => transport = _Transport(backend),
      );
      await _type(tester, 'Session name', 'a' * 81);

      await _saveDraft(tester);
      await tester.pumpAndSettle();

      expect(transport.posts, isEmpty);
      expect(find.text('Use 80 characters or fewer.'), findsOneWidget);
    });

    testWidgets('may leave the required fields empty', (tester) async {
      late _Transport transport;
      await _open(
        tester,
        '/create/new',
        (backend) => transport = _Transport(backend),
      );
      await _type(tester, 'Min participants', '3');

      await _saveDraft(tester);
      await tester.pumpAndSettle();

      expect(transport.posts, hasLength(1));
      expect(find.text('Session name'), findsNothing); // left Create
    });

    testWidgets('marks the field of an API refusal', (tester) async {
      await _open(
        tester,
        '/create/new',
        (backend) => _Transport(backend, refuse: 'name'),
      );
      await _type(tester, 'Session name', 'Badminton Doubles');

      await _saveDraft(tester);
      await tester.pumpAndSettle();

      final name = find.widgetWithText(TikumTextField, 'Session name');
      expect(name, findsOneWidget);
      expect(
        find.descendant(of: name, matching: find.text(apiFieldError)),
        findsOneWidget,
      );
    });
  });
}
