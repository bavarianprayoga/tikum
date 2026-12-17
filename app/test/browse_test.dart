import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart' show TikumApi;
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/features/auth/auth_state.dart';

import 'test_app.dart';

Finder _inTabBar(String label) {
  return find.descendant(
    of: find.byType(TikumTabBar),
    matching: find.text(label),
  );
}

Finder _textField(int index) => find.byType(EditableText).at(index);

/// Records the GET /sessions queries and answers from the sample backend.
class _SearchRecorder implements ApiTransport {
  _SearchRecorder(this._backend);

  final SampleBackend _backend;
  final searches = <Map<String, String>>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) {
    if (method == 'GET' && path == '/sessions') searches.add(query ?? {});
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

  testWidgets('searching "padel" on Discover shows two sessions', (
    tester,
  ) async {
    await pumpTikumApp(tester);

    await tester.tap(_inTabBar('Discover'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(EditableText), 'padel');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('2 sessions for “padel”'), findsOneWidget);
    expect(find.text('Padel Fun Match'), findsOneWidget);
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
    await tester.tap(find.bySemanticsLabel('Filter'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('More filters'));
    await tester.tap(find.text('More filters'));
    await tester.pumpAndSettle();
    final slots = find.byType(TikumToggle);
    await tester.ensureVisible(slots);
    await tester.tap(slots);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show sessions'));
    await tester.pumpAndSettle();
    expect(recorder.searches.last, isNot(plain));

    await tester.enterText(find.byType(EditableText), '');
    await tester.pumpAndSettle();
    await search('padel');

    expect(recorder.searches.last, plain);
  });

  testWidgets('the Sessions tab shows Board Game Night under Today', (
    tester,
  ) async {
    await pumpTikumApp(tester);

    await tester.tap(_inTabBar('Sessions'));
    await tester.pumpAndSettle();

    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Board Game Night'), findsOneWidget);
  });
}
