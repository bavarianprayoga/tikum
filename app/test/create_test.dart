import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/core/widgets/motion_widgets.dart';
import 'package:tikum/features/sessions/create_session_screen.dart';

import 'test_app.dart';

Finder _createTab() => find.descendant(
  of: find.byType(TikumTabBar),
  matching: find.text('Create'),
);

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(TikumTextField, label),
  matching: find.byType(TextField),
);

/// Create tab -> drafts sheet -> "New session".
Future<void> _openNewForm(WidgetTester tester) async {
  await tester.tap(_createTab());
  await tester.pumpAndSettle();
  await tester.tap(find.text('New session'));
  await tester.pumpAndSettle();
  expect(find.byType(CreateSessionScreen), findsOneWidget);
}

/// Answers from the sample backend, but every DELETE fails like a lost
/// connection.
class _RefuseDelete implements ApiTransport {
  _RefuseDelete(this._backend);

  final SampleBackend _backend;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'DELETE') {
      throw const TikumApiException(0, connectionErrorMessage);
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

void main() {
  testWidgets('the Create tab lists the drafts', (tester) async {
    await pumpTikumApp(tester);

    await tester.tap(_createTab());
    await tester.pumpAndSettle();

    expect(find.text('New session'), findsOneWidget);
    expect(find.text('Drafts'), findsOneWidget);
    expect(find.text('Futsal Night'), findsOneWidget);
    expect(find.text('Sports · Thu 20 Nov, 20:00'), findsOneWidget);
    expect(find.text('Edited Thu 13 Nov'), findsOneWidget);
    expect(find.text('Untitled session'), findsOneWidget);
  });

  testWidgets('deleting a draft closes the sheet and offers Undo', (
    tester,
  ) async {
    await pumpTikumApp(tester);

    await tester.tap(_createTab());
    await tester.pumpAndSettle();
    // Last edited first: "Untitled session" is the first row.
    await tester.tap(find.bySemanticsLabel('Delete draft').first);
    await tester.pumpAndSettle();

    // The toast shows on the page, not behind the sheet.
    expect(find.byType(TikumSheet), findsNothing);
    expect(find.text('Draft deleted'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);

    await tester.tap(_createTab());
    await tester.pumpAndSettle();
    expect(find.text('Untitled session'), findsNothing);
    expect(find.text('Futsal Night'), findsOneWidget);
  });

  testWidgets('Undo keeps the draft: the DELETE waits for the toast', (
    tester,
  ) async {
    await pumpTikumApp(tester);

    await tester.tap(_createTab());
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Delete draft').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    await tester.tap(_createTab());
    await tester.pumpAndSettle();
    expect(find.text('Untitled session'), findsOneWidget);
    expect(find.text('Futsal Night'), findsOneWidget);
  });

  testWidgets('a refused delete says so and keeps the draft', (tester) async {
    final backend = fileBackedBackend();
    await pumpTikumApp(
      tester,
      api: TikumApi(backend: backend, live: _RefuseDelete(backend)),
    );

    await tester.tap(_createTab());
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Delete draft').first);
    await tester.pumpAndSettle();
    expect(find.text('Draft deleted'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5)); // Undo passes
    await tester.pumpAndSettle();

    expect(find.text(connectionErrorMessage), findsOneWidget);
    await tester.tap(_createTab());
    await tester.pumpAndSettle();
    expect(find.text('Untitled session'), findsOneWidget);
  });

  testWidgets('Create session with empty fields shows the required errors', (
    tester,
  ) async {
    await pumpTikumApp(tester);
    await _openNewForm(tester);

    await tester.tap(find.widgetWithText(TikumButton, 'Create session'));
    await tester.pumpAndSettle();

    expect(find.text('Give your session a name'), findsOneWidget);
    expect(
      find.text('Choose a category so people can find it'),
      findsOneWidget,
    );
    expect(find.text('Add where the session happens'), findsOneWidget);
    expect(find.byType(CreateSessionScreen), findsOneWidget);
  });

  group('the form checks what the API checks', () {
    Future<void> submit(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(TikumButton, 'Create session'));
      await tester.pumpAndSettle();
    }

    for (final (label, value, error) in [
      ('Min participants', '1', 'The minimum must be at least 2.'),
      ('Max participants', '101', 'The maximum is 100.'),
      ('Session name', 'x' * 81, 'Use 80 characters or fewer.'),
    ]) {
      testWidgets('$label $value', (tester) async {
        await pumpTikumApp(tester);
        await _openNewForm(tester);
        await tester.ensureVisible(_field(label));
        await tester.enterText(_field(label), value);
        await submit(tester);
        expect(find.text(error), findsOneWidget);
      });
    }

    testWidgets('a price under Rp1.000', (tester) async {
      await pumpTikumApp(tester);
      await _openNewForm(tester);
      await tester.ensureVisible(find.text('Per person'));
      await tester.tap(find.text('Per person'));
      await tester.pumpAndSettle();
      await tester.enterText(_field('Price per person'), '500');
      await submit(tester);
      expect(find.text('Enter a price of at least Rp1.000.'), findsOneWidget);
    });

    testWidgets('Others without an activity', (tester) async {
      await pumpTikumApp(tester);
      await _openNewForm(tester);
      await tester.ensureVisible(find.text('Others'));
      await tester.tap(find.text('Others'));
      await tester.pumpAndSettle();
      await submit(tester);
      expect(find.text('Name the activity, e.g. Camping'), findsOneWidget);
    });
  });

  testWidgets('Split total shows the per-person range', (tester) async {
    await pumpTikumApp(tester);
    await _openNewForm(tester);

    await tester.ensureVisible(find.text('Split total'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Split total'));
    await tester.pumpAndSettle();

    await tester.enterText(_field('Total cost'), 'Rp400k');
    await tester.enterText(_field('Min participants'), '4');
    await tester.enterText(_field('Max participants'), '8');
    await tester.pumpAndSettle();

    expect(find.text('Rp50k–100k per person'), findsOneWidget);
    expect(
      find.text('The final price follows the final participant count.'),
      findsOneWidget,
    );
  });

  // app-structure.md § Create session: one page, required fields first and
  // the rarely changed ones folded under More options.
  group('the one-page form', () {
    testWidgets('has no "required" line and labels the optional fields', (
      tester,
    ) async {
      await pumpTikumApp(tester);
      await _openNewForm(tester);

      expect(find.textContaining('Fields marked'), findsNothing);
      expect(find.text('Description (optional)'), findsOneWidget);
      expect(find.bySemanticsLabel('Cover photo'), findsOneWidget);
    });

    testWidgets('Start and End time say when the session runs', (tester) async {
      await pumpTikumApp(tester);
      await _openNewForm(tester);
      // The sample "now" is Fri 14 Nov 2025, 19:30; the default start is
      // tomorrow 19:00 for 2 hours.
      expect(find.text('Sat 15 Nov, 19:00'), findsOneWidget);

      await tester.ensureVisible(find.text('Sat 15 Nov, 21:00'));
      await tester.tap(find.text('Sat 15 Nov, 21:00'));
      await tester.pumpAndSettle();
      await enterPickerTime(tester, '22', '00');
      expect(find.text('Sat 15 Nov, 19:00'), findsOneWidget);

      // An earlier start moves the end with it.
      await tester.tap(find.text('Sat 15 Nov, 19:00'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('14'));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Fri 14 Nov, 19:00'), findsOneWidget);
      expect(find.text('Fri 14 Nov, 22:00'), findsOneWidget);

      // Today 19:00 has passed.
      await tester.tap(find.widgetWithText(TikumButton, 'Create session'));
      await tester.pumpAndSettle();
      expect(find.text(startTooSoonMessage), findsOneWidget);
    });

    testWidgets('− and + step the participant counts within their limits', (
      tester,
    ) async {
      await pumpTikumApp(tester);
      await _openNewForm(tester);
      String text(String label) => tester
          .widget<TikumTextField>(find.widgetWithText(TikumTextField, label))
          .controller!
          .text;

      final fewer = find.bySemanticsLabel('Decrease Min participants');
      await tester.ensureVisible(fewer);
      for (var i = 0; i < 3; i++) {
        await tester.tap(fewer);
        await tester.pump();
      }
      // 4 -> 3 -> 2, and never under 2.
      expect(text('Min participants'), '2');

      await tester.tap(find.bySemanticsLabel('Increase Max participants'));
      await tester.pump();
      expect(text('Max participants'), '9');
    });

    testWidgets('privacy explains only the chosen option', (tester) async {
      await pumpTikumApp(tester);
      await _openNewForm(tester);
      expect(find.text('Anyone can join.'), findsOneWidget);

      await tester.ensureVisible(find.text('Request'));
      await tester.tap(find.text('Request'));
      await tester.pumpAndSettle();
      expect(find.text('You approve each person.'), findsOneWidget);
      expect(find.text('Anyone can join.'), findsNothing);
    });

    testWidgets('More options shows its values folded and opens on an error', (
      tester,
    ) async {
      await pumpTikumApp(tester);
      await _openNewForm(tester);
      final summary = find.text('1 hour before start · Auto-cancel off');
      expect(summary, findsOneWidget);
      expect(find.text('0 reserved'), findsOneWidget);
      bool folded() => tester
          .widget<TikumCollapsible>(
            find
                .ancestor(
                  of: find.widgetWithText(TikumTextField, 'Reserved spots'),
                  matching: find.byType(TikumCollapsible),
                )
                .first,
          )
          .collapsed;
      expect(folded(), isTrue);

      await tester.ensureVisible(find.text('More options'));
      await tester.tap(find.text('More options'));
      await tester.pumpAndSettle();
      expect(folded(), isFalse);
      await tester.enterText(_field('Reserved spots'), '8');
      await tester.tap(find.text('More options'));
      await tester.pumpAndSettle();
      expect(folded(), isTrue);

      await tester.tap(find.widgetWithText(TikumButton, 'Create session'));
      await tester.pumpAndSettle();
      expect(folded(), isFalse);
      expect(
        find.text(
          'Reserved spots must leave room for you and other participants.',
        ),
        findsOneWidget,
      );
    });
  });
}
