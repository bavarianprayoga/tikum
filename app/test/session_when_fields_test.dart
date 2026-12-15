import 'dart:io';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/clock.dart' show toJakarta;
import 'package:tikum/core/theme.dart';
import 'package:tikum/features/sessions/create_widgets.dart';

import 'test_app.dart' show enterPickerTime;

/// Sat 15 Nov 2025, 19:00 Asia/Jakarta, within the sample clock's future.
final _start = DateTime.utc(2025, 11, 15, 12);

/// [SessionWhenFields] on a page [width] wide, keeping what is picked.
class _Harness extends StatefulWidget {
  const _Harness({this.unset = false, this.width = 412, this.textScale = 1});

  final bool unset;
  final double width;
  final double textScale;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  DateTime start = _start;
  DateTime end = _start.add(const Duration(hours: 2));
  late bool unset = widget.unset;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: tikumTheme(),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(widget.textScale)),
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: widget.width - 32,
              child: SessionWhenFields(
                start: start,
                end: end,
                unset: unset,
                onChanged: (s, e) => setState(() {
                  start = s;
                  end = e;
                  unset = false;
                }),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Finder _box(String label) => find.widgetWithText(SessionPickerField, label);

Finder _value(String label, String text) =>
    find.descendant(of: _box(label), matching: find.text(text));

void main() {
  testWidgets('Start and End are side by side with their day and time', (
    tester,
  ) async {
    await tester.pumpWidget(const _Harness());

    expect(_value('Start time', 'Sat 15 Nov, 19:00'), findsOneWidget);
    expect(_value('End time', 'Sat 15 Nov, 21:00'), findsOneWidget);
    final start = tester.getRect(_box('Start time'));
    final end = tester.getRect(_box('End time'));
    expect(start.top, end.top);
    expect(start.width, end.width);
    expect(end.left - start.right, 12);
  });

  testWidgets('End asks for a time only, the next day when not after Start', (
    tester,
  ) async {
    await tester.pumpWidget(const _Harness());

    await tester.tap(_box('End time'));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsNothing);
    await enterPickerTime(tester, '22', '30');
    expect(_value('Start time', 'Sat 15 Nov, 19:00'), findsOneWidget);
    expect(_value('End time', 'Sat 15 Nov, 22:30'), findsOneWidget);

    await tester.tap(_box('End time'));
    await tester.pumpAndSettle();
    await enterPickerTime(tester, '01', '00');
    expect(_value('End time', 'Sun 16 Nov, 01:00'), findsOneWidget);
  });

  testWidgets('a new Start moves End with it', (tester) async {
    await tester.pumpWidget(const _Harness());

    await tester.tap(_box('Start time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('17'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await enterPickerTime(tester, '08', '15');

    expect(_value('Start time', 'Mon 17 Nov, 08:15'), findsOneWidget);
    expect(_value('End time', 'Mon 17 Nov, 10:15'), findsOneWidget);
  });

  testWidgets('cancelling the time keeps both as they were', (tester) async {
    await tester.pumpWidget(const _Harness());

    await tester.tap(_box('Start time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('17'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(_value('Start time', 'Sat 15 Nov, 19:00'), findsOneWidget);
    expect(_value('End time', 'Sat 15 Nov, 21:00'), findsOneWidget);
  });

  testWidgets('with no time chosen, End asks for the start first', (
    tester,
  ) async {
    await tester.pumpWidget(const _Harness(unset: true));
    expect(find.text('Choose a time'), findsNWidgets(2));

    await tester.tap(_box('End time'));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await enterPickerTime(tester, '20', '00');

    expect(find.text('Choose a time'), findsNothing);
    expect(_value('Start time', 'Sat 15 Nov, 20:00'), findsOneWidget);
    expect(_value('End time', 'Sat 15 Nov, 22:00'), findsOneWidget);
    final state = tester.state<_HarnessState>(find.byType(_Harness));
    expect(toJakarta(state.start).hour, 20);
  });

  // Up to a 2x phone font with Text size Extra large: wrapped, never cut off.
  for (final scale in [1.0, 1.3, 2.0, 2.6]) {
    testWidgets('shows the whole value at ${scale}x on a 360 dp phone', (
      tester,
    ) async {
      // The app's own font: the test font is far wider.
      await tester.runAsync(() async {
        final bytes = File('assets/fonts/PlusJakartaSans-Regular.ttf')
            .readAsBytes()
            .then((b) => b.buffer.asByteData());
        await (FontLoader('Plus Jakarta Sans')..addFont(bytes)).load();
      });
      await tester.pumpWidget(_Harness(width: 360, textScale: scale));

      for (final text in ['Sat 15 Nov, 19:00', 'Sat 15 Nov, 21:00']) {
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: find.text(text), matching: find.byType(RichText)),
        );
        expect(paragraph.didExceedMaxLines, isFalse, reason: text);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
