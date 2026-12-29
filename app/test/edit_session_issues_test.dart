import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart'
    show ApiIssue, ApiTransport, TikumApiException;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/features/sessions/create_session_screen.dart';
import 'package:tikum/features/sessions/create_widgets.dart';
import 'package:tikum/features/sessions/edit_session_screen.dart';

import 'test_app.dart';

/// Answers from the sample backend, but refuses [refused] with a
/// `400 VALIDATION_FAILED` on
/// `max_participants`, `address`, `description`, `category_id` and
/// `confirmation_deadline` (conventions.md § Errors).
class _RefusingTransport implements ApiTransport {
  _RefusingTransport(this._backend, this.refused);

  final SampleBackend _backend;
  final (String method, String path) refused;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) {
    if ((method, path) == refused) {
      throw const TikumApiException(
        400,
        'Some details need fixing.',
        code: 'VALIDATION_FAILED',
        issues: [
          ApiIssue(path: ['max_participants'], code: 'too_small'),
          ApiIssue(path: ['address'], code: 'too_big'),
          ApiIssue(path: ['description'], code: 'too_big'),
          ApiIssue(path: ['category_id'], code: 'invalid'),
          ApiIssue(path: ['confirmation_deadline'], code: 'invalid'),
        ],
      );
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

Finder _errorUnder(String label) => find.descendant(
  of: find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate(
      (w) => w is TikumTextField || w is SessionPickerField,
    ),
  ),
  matching: find.text(apiFieldError),
);

void main() {
  // architecture.md § API client: VALIDATION_FAILED maps issues[].path to
  // form fields, in Edit session as in Create.
  // s19 Coffee Cupping: per person Rp60k, 4–6 people, hosted by the user.
  for (final (save, label, value, newSession) in const [
    ('saved in place', 'Max people', '8', false),
    ('creating a new session', 'Price per person', '70000', true),
  ]) {
    testWidgets('API issues show under the Edit fields when $save', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1236, 2751);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final backend = fileBackedBackend();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            apiProvider.overrideWithValue(
              TikumApi(
                backend: backend,
                live: _RefusingTransport(
                  backend,
                  newSession
                      ? ('POST', '/sessions/s19/reschedule')
                      : ('PATCH', '/sessions/s19'),
                ),
              ),
            ),
          ],
          child: MaterialApp(
            theme: tikumTheme(),
            home: const EditSessionScreen(sessionId: 's19'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.descendant(
          of: find.widgetWithText(TikumTextField, label),
          matching: find.byType(TextField),
        ),
        value,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      if (newSession) {
        await tester.tap(find.text('Create new session'));
        await tester.pumpAndSettle();
      }

      expect(find.text('Some details need fixing.'), findsOneWidget);
      expect(_errorUnder('Max people'), findsOneWidget);
      expect(_errorUnder('Location'), findsOneWidget);
      expect(_errorUnder('Description (optional)'), findsOneWidget);

      // Audit B10: typing clears the field's error, as in Create.
      await tester.enterText(
        find.descendant(
          of: find.widgetWithText(TikumTextField, 'Max people'),
          matching: find.byType(TextField),
        ),
        '9',
      );
      // The message line fades out (motion phase A).
      await tester.pumpAndSettle();
      expect(_errorUnder('Max people'), findsNothing);
      expect(_errorUnder('Location'), findsOneWidget);

      // So does picking another category or deadline: those errors stayed.
      await tester.pump(const Duration(seconds: 5)); // the toast goes
      await tester.pumpAndSettle();
      Finder inCategory(String text) => find.descendant(
        of: find.byType(SessionCategoryChips),
        matching: find.text(text),
      );
      expect(inCategory(apiFieldError), findsOneWidget);
      await tester.ensureVisible(inCategory('Sports'));
      await tester.tap(inCategory('Sports'));
      await tester.pumpAndSettle();
      expect(inCategory(apiFieldError), findsNothing);

      expect(_errorUnder('Confirmation deadline'), findsOneWidget);
      final deadline = find.widgetWithText(
        SessionPickerField,
        'Confirmation deadline',
      );
      await tester.ensureVisible(deadline);
      await tester.tap(deadline);
      await tester.pumpAndSettle();
      await tester.tap(find.text('2 hours before start'));
      await tester.pumpAndSettle();
      expect(_errorUnder('Confirmation deadline'), findsNothing);
    });
  }
}
