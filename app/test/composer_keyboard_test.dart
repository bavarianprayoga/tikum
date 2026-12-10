import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';

/// The space above and below the message field, inside the composer.
({double above, double below}) _gaps(WidgetTester tester) {
  final composer = tester.getRect(find.byType(TikumComposer));
  final field = tester.getRect(find.byType(TextField));
  return (
    above: field.top - composer.top,
    below: composer.bottom - field.bottom,
  );
}

void main() {
  testWidgets('the keyboard leaves the same space above and below the field', (
    tester,
  ) async {
    final view = tester.view;
    addTearDown(view.reset);
    // A gesture bar of 24.
    view.viewPadding = FakeViewPadding(bottom: 24 * view.devicePixelRatio);
    view.padding = FakeViewPadding(bottom: 24 * view.devicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: tikumTheme(),
        home: const Scaffold(
          body: Column(
            children: [
              Expanded(child: SizedBox()),
              TikumComposer(),
            ],
          ),
        ),
      ),
    );

    // Keyboard closed: 10 above, the gesture bar plus 12 below.
    expect(_gaps(tester), (above: 10.0, below: 36.0));
    final screen = tester.getSize(find.byType(Scaffold)).height;
    final fieldBottom = tester.getRect(find.byType(TextField)).bottom;

    // The keyboard's first 20: it takes the space, the field stays put.
    view.viewInsets = FakeViewPadding(bottom: 20 * view.devicePixelRatio);
    view.padding = FakeViewPadding(bottom: 4 * view.devicePixelRatio);
    await tester.pump();
    expect(tester.getRect(find.byType(TextField)).bottom, fieldBottom);

    // Open: 10 and 10.
    view.viewInsets = FakeViewPadding(bottom: 300 * view.devicePixelRatio);
    view.padding = FakeViewPadding.zero;
    await tester.pump();
    expect(_gaps(tester), (above: 10.0, below: 10.0));
    expect(tester.getRect(find.byType(TikumComposer)).bottom, screen - 300);

    // Closed again.
    view.resetViewInsets();
    view.padding = FakeViewPadding(bottom: 24 * view.devicePixelRatio);
    await tester.pump();
    expect(_gaps(tester), (above: 10.0, below: 36.0));
  });

  testWidgets('without a system bar the field sits 28 above the edge', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: tikumTheme(),
        home: const Scaffold(
          body: Column(
            children: [
              Expanded(child: SizedBox()),
              TikumComposer(),
            ],
          ),
        ),
      ),
    );

    expect(_gaps(tester), (above: 10.0, below: 28.0));
  });
}
