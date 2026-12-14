import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/inputs.dart';

import 'test_app.dart';

// architecture.md § API client: free-text fields stop at the API's length
// limit, so a length never comes back as `400 VALIDATION_FAILED`.

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    theme: tikumTheme(),
    home: Scaffold(body: child),
  ),
);

void main() {
  testWidgets('a text field with maxLength stops typing and pasting there', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await _pump(
      tester,
      TikumTextField(label: 'Group name', controller: controller, maxLength: 5),
    );

    await tester.enterText(find.byType(TextField), 'Sunmori Crew');
    expect(controller.text, 'Sunmo');
  });

  testWidgets('without maxLength nothing is cut', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await _pump(
      tester,
      TikumTextField(label: 'Session name', controller: controller),
    );

    await tester.enterText(find.byType(TextField), 'x' * 120);
    expect(controller.text.length, 120);
  });

  testWidgets('the composer holds a message of up to 4000 characters', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await _pump(
      tester,
      Align(
        alignment: Alignment.bottomCenter,
        child: TikumComposer(controller: controller, onSend: () {}),
      ),
    );

    await tester.enterText(find.byType(TextField), 'a' * 4100);
    expect(controller.text.length, 4000);
  });

  // GET /sessions takes q up to 100 characters, so a longer search would
  // fail to load.
  for (final path in ['/discover', '/discover/category/sports']) {
    testWidgets('$path searches up to 100 characters', (tester) async {
      await pumpTikumApp(tester);
      GoRouter.of(tester.element(find.byType(Scaffold).first)).go(path);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.descendant(
          of: find.byType(TikumSearchField),
          matching: find.byType(TextField),
        ),
        'a' * 150,
      );
      await tester.pump();
      final field = tester.widget<TextField>(
        find.descendant(
          of: find.byType(TikumSearchField),
          matching: find.byType(TextField),
        ),
      );
      expect(field.controller!.text.length, 100);
    });
  }
}
