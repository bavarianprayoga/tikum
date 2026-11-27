import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/features/auth/auth_state.dart';

import 'test_app.dart';

Finder _inTabBar(String label) {
  return find.descendant(
    of: find.byType(TikumTabBar),
    matching: find.text(label),
  );
}

Finder _textField(int index) => find.byType(EditableText).at(index);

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
