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
    await tester.enterText(_textField(1), 'abcde');
    await tester.tap(find.widgetWithText(TikumButton, 'Log in'));
    await tester.pumpAndSettle();

    expect(find.text(wrongLoginMessage), findsOneWidget);
    expect(find.byType(TikumTabBar), findsNothing);
  });

  testWidgets('sign up with a taken username shows the error', (tester) async {
    await pumpTikumApp(tester, signedIn: false);

    await tester.tap(find.text('Sign up'));
    await tester.pumpAndSettle();
    expect(find.text('Create your account'), findsOneWidget);

    await tester.enterText(_textField(0), 'Alvin Wijaya');
    await tester.enterText(_textField(1), 'alvin');
    await tester.enterText(_textField(2), 'alvin@mail.com');
    await tester.enterText(_textField(3), 'secret123');
    await tester.enterText(_textField(4), 'secret123');
    final button = find.widgetWithText(TikumButton, 'Sign up');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(find.text(usernameTakenMessage), findsOneWidget);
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

  // A field's error sits above Sign up, which a short screen scrolled to.
  testWidgets('a sign-up field error is scrolled into view', (tester) async {
    await pumpTikumApp(tester, signedIn: false);
    tester.view.physicalSize = const Size(1080, 1500); // 360 x 500
    await tester.tap(find.text('Sign up'));
    await tester.pumpAndSettle();

    await tester.enterText(_textField(0), 'Alvin Wijaya');
    await tester.enterText(_textField(1), 'alvin');
    await tester.enterText(_textField(2), 'alvin@mail.com');
    await tester.enterText(_textField(3), 'secret123');
    await tester.enterText(_textField(4), 'secret123');
    final button = find.widgetWithText(TikumButton, 'Sign up');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    expect(tester.getRect(_textField(1)).bottom, lessThan(0));
    await tester.tap(button);
    await tester.pumpAndSettle();

    final error = tester.getRect(find.text(usernameTakenMessage));
    expect(error.top, greaterThanOrEqualTo(0));
    expect(error.bottom, lessThanOrEqualTo(500));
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
