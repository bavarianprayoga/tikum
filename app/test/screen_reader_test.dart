import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/core/widgets/inputs.dart';

Future<void> _pump(WidgetTester tester, Widget home) =>
    tester.pumpWidget(MaterialApp(theme: tikumTheme(), home: home));

void main() {
  // A dialog opened without a word, and its title wasn't a heading.
  testWidgets('a dialog says its title as it opens', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showTikumDialog<void>(
              context,
              builder: (_) => TikumDialog(
                title: 'Leave this session?',
                confirmLabel: 'Leave',
                onConfirm: () {},
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Leave this session?')),
      matchesSemantics(
        label: 'Leave this session?',
        isHeader: true,
        namesRoute: true,
      ),
    );
    semantics.dispose();
  });

  // The disabled button had no action, so nothing said what was missing.
  testWidgets('the main button of an invalid form says what is missing', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var shown = false;
    await _pump(
      tester,
      StatefulBuilder(
        builder: (context, setState) => Scaffold(
          body: TikumTextField(
            label: 'Name',
            errorText: shown ? 'Enter your name' : null,
          ),
          bottomNavigationBar: TikumActionBar(
            primaryLabel: 'Save changes',
            onPrimary: null,
            onInvalidPrimary: () => setState(() => shown = true),
          ),
        ),
      ),
    );
    tester.semantics.tap(find.semantics.byLabel('Save changes'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Enter your name')),
      matchesSemantics(label: 'Enter your name', isLiveRegion: true),
    );
    semantics.dispose();
  });
}
