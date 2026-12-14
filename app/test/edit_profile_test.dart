import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show Scaffold, TextField;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/features/auth/auth_state.dart';

import 'test_app.dart';

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(TikumTextField, label),
  matching: find.byType(TextField),
);

void main() {
  // Onboarding's username rule, so the field says what's wrong instead of
  // the API's VALIDATION_FAILED toast.
  testWidgets('Edit profile checks the username as onboarding does', (
    tester,
  ) async {
    await pumpTikumApp(tester);
    GoRouter.of(tester.element(find.byType(Scaffold).first))
        .push<void>('/profile/edit');
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).last),
    );
    final before = container.read(meProvider).requireValue.username;

    for (final (text, message) in [
      ('@', usernameRequiredMessage),
      ('ab', invalidUsernameMessage),
      ('@my name', invalidUsernameMessage),
      ('_alvin', invalidUsernameMessage),
    ]) {
      await tester.enterText(_field('Username'), text);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget, reason: text);
    }
    expect(container.read(meProvider).requireValue.username, before);
  });
}
