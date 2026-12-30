import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/inputs.dart';

import '../test_app.dart';

import 'package:tikum/features/discover/filter_sheet.dart';

void main() {
  testWidgets('the full filters show their hours at 2x', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiProvider.overrideWithValue(TikumApi(backend: fileBackedBackend())),
        ],
        child: MaterialApp(
          theme: tikumTheme(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 800),
              textScaler: TextScaler.linear(2),
            ),
            child: Scaffold(body: FilterSheet(initial: SessionQuery())),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final f = find.text(label);
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap('Tomorrow');
    expect(
      tester
          .widget<TikumChip>(find.widgetWithText(TikumChip, 'Tomorrow'))
          .selected,
      isTrue,
    );
    await tap('Afternoon, 11:00–19:00');
    expect(find.text('Start'), findsNothing);
    await tap('Custom');
    expect(find.text('Start'), findsOneWidget);
    expect(find.text('End'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('every half-hour start from 05:00 fits a whole two-hour session', () {
    int minutes(String value) =>
        int.parse(value.substring(0, 2)) * 60 + int.parse(value.substring(3));
    for (var start = 300; start < 1440; start += 30) {
      expect(
        timeGroups.any(
          (g) =>
              minutes(g.$2) <= start &&
              (g.$3 == null || minutes(g.$3!) >= start + 120),
        ),
        isTrue,
        reason: 'start minute $start',
      );
    }
  });
}
