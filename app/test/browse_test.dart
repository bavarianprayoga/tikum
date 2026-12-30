import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/providers.dart' show TikumApi, TikumApiException;
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/inputs.dart';

import 'test_app.dart';

Finder _inTabBar(String label) {
  return find.descendant(
    of: find.byType(TikumTabBar),
    matching: find.text(label),
  );
}

Finder _textField(int index) => find.byType(EditableText).at(index);

/// Records the GET /sessions queries and answers from the sample backend.
/// GET /categories fails while [noCategories].
class _SearchRecorder implements ApiTransport {
  _SearchRecorder(this._backend);

  final SampleBackend _backend;
  final searches = <Map<String, String>>[];
  bool noCategories = false;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'GET' && path == '/sessions') searches.add(query ?? {});
    if (noCategories && path == '/categories') {
      throw const TikumApiException(404, 'Gone');
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

void main() {
  testWidgets('login with a 5-character password shows the error', (
    tester,
  ) async {
    await pumpTikumApp(tester, signedIn: false);

    await tester.enterText(_textField(0), 'alvin@mail.com');
    await tester.tap(find.widgetWithText(TikumButton, 'Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your password'), findsOneWidget);

    await tester.enterText(_textField(0), 'abcde');
    await tester.tap(find.widgetWithText(TikumButton, 'Log in'));
    await tester.pumpAndSettle();

    expect(find.text(wrongPasswordMessage), findsOneWidget);
    expect(find.byType(TikumTabBar), findsNothing);
  });

  testWidgets('the email picks the next step', (tester) async {
    await pumpTikumApp(tester, signedIn: false);
    final continueButton = find.widgetWithText(TikumButton, 'Continue');

    await tester.enterText(_textField(0), 'alvin');
    await tester.tap(continueButton);
    await tester.pumpAndSettle();
    expect(find.text(invalidEmailMessage), findsOneWidget);

    await tester.enterText(_textField(0), 'google@mail.com');
    await tester.tap(continueButton);
    await tester.pumpAndSettle();
    expect(find.text(googleAccountMessage), findsOneWidget);

    await tester.enterText(_textField(0), 'new@mail.com');
    await tester.tap(continueButton);
    await tester.pumpAndSettle();
    expect(find.text('new@mail.com'), findsOneWidget);
    await tester.enterText(_textField(0), 'secret123');
    await tester.enterText(_textField(1), 'secret12');
    await tester.tap(find.widgetWithText(TikumButton, 'Continue'));
    await tester.pumpAndSettle();
    expect(find.text(passwordMismatchMessage), findsOneWidget);

    // Back returns to the email with nothing typed kept.
    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    expect(continueButton, findsOneWidget);
    await tester.tap(continueButton);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(_textField(0)).controller.text, '');
  });

  // app-structure.md § Discover: a category and a search are the same page.
  // Some categories began with an 8 km filter that nothing showed.
  testWidgets('a category and a search have the same chips, all off', (
    tester,
  ) async {
    final backend = fileBackedBackend();
    final recorder = _SearchRecorder(backend);
    await pumpTikumApp(
      tester,
      api: TikumApi(backend: backend, live: recorder),
    );
    List<String> chips() => [
      for (final chip in tester.widgetList<TikumChip>(find.byType(TikumChip)))
        '${chip.label}${chip.selected || (chip.badge ?? 0) > 0 ? ' on' : ''}',
    ];
    const all = [
      'Filters',
      'Any date',
      'Any time',
      'Any distance',
      'Any area',
      'Any fee',
      'Open spots',
    ];
    await tester.tap(_inTabBar('Discover'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'padel');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(chips(), all);
    expect(recorder.searches.last.keys, isNot(contains('max_distance_km')));

    await tester.enterText(find.byType(EditableText), '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sports'));
    await tester.pumpAndSettle();
    expect(chips(), all);
    expect(recorder.searches.last.keys, contains('category_id'));
    expect(recorder.searches.last.keys, isNot(contains('max_distance_km')));
  });

  testWidgets('no results in a category lead back to the categories', (
    tester,
  ) async {
    await pumpTikumApp(tester);
    await tester.tap(_inTabBar('Discover'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sports'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'underwater hockey');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('No sessions found'), findsOneWidget);
    expect(find.text('0 sessions'), findsNothing);

    await tester.tap(find.text('Browse categories'));
    await tester.pumpAndSettle();
    expect(find.text('Food & Drinks'), findsOneWidget);
    expect(find.byType(TikumChip), findsNothing);
  });

  // The sessions wait for the category's id, which comes from them.
  testWidgets('a category says when the categories fail, and tries again', (
    tester,
  ) async {
    final backend = fileBackedBackend();
    final recorder = _SearchRecorder(backend)..noCategories = true;
    await pumpTikumApp(
      tester,
      api: TikumApi(backend: backend, live: recorder),
    );
    GoRouter.of(tester.element(find.byType(TikumTabBar)))
        .go('/discover/category/sports');
    await tester.pumpAndSettle();
    expect(find.text("Couldn't load sessions"), findsOneWidget);
    expect(recorder.searches, isEmpty);

    recorder.noCategories = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't load sessions"), findsNothing);
    expect(recorder.searches, isNotEmpty);
  });

  // Audit B4: the categories page shows no filters, so clearing the
  // keyword drops them.
  testWidgets('a new search after clearing the keyword has no old filters', (
    tester,
  ) async {
    final backend = fileBackedBackend();
    final recorder = _SearchRecorder(backend);
    await pumpTikumApp(
      tester,
      api: TikumApi(backend: backend, live: recorder),
    );
    await tester.tap(_inTabBar('Discover'));
    await tester.pumpAndSettle();
    Future<void> search(String text) async {
      await tester.enterText(find.byType(EditableText), text);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
    }

    await search('padel');
    final plain = recorder.searches.last;
    await tester.ensureVisible(find.text('Open spots'));
    await tester.tap(find.text('Open spots'));
    await tester.pumpAndSettle();
    expect(recorder.searches.last, isNot(plain));

    await tester.enterText(find.byType(EditableText), '');
    await tester.pumpAndSettle();
    await search('padel');

    expect(recorder.searches.last, plain);
  });

  // Nothing on the results said that filters were on.
  testWidgets('search results show their filters, and Reset clears them all', (
    tester,
  ) async {
    final backend = fileBackedBackend();
    final recorder = _SearchRecorder(backend);
    await pumpTikumApp(
      tester,
      api: TikumApi(backend: backend, live: recorder),
    );
    await tester.tap(_inTabBar('Discover'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'padel');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    final plain = recorder.searches.last;
    final filter = find.widgetWithText(TikumChip, 'Filters');
    int? filtersOn() => tester.widget<TikumChip>(filter).badge;
    expect(filtersOn(), 0);

    await tester.tap(filter);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Today'));
    await tester.ensureVisible(find.text('Free'));
    await tester.tap(find.text('Free'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show sessions'));
    await tester.pumpAndSettle();
    expect(recorder.searches.last, isNot(plain));
    expect(filtersOn(), 2);

    await tester.tap(filter);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show sessions'));
    await tester.pumpAndSettle();
    expect(recorder.searches.last, plain);
    expect(filtersOn(), 0);
  });
}
