import 'dart:async' show unawaited;
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/rows.dart';
import 'package:tikum/features/participants/mark_attendance_screen.dart';

TikumApi _testApi() => TikumApi(
  backend: SampleBackend(
    loadAsset: (key) async => File(key).readAsStringSync(),
  ),
);

/// Mark attendance of s22 (hosted by the user, ended), over an empty page.
Future<void> _pump(WidgetTester tester) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiProvider.overrideWithValue(_testApi())],
      child: MaterialApp(theme: tikumTheme(), home: const Scaffold()),
    ),
  );
  unawaited(
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .push(
          MaterialPageRoute<void>(
            builder: (_) => const MarkAttendanceScreen(sessionId: 's22'),
          ),
        ),
  );
  await tester.pumpAndSettle();
}

List<bool?> _checks(WidgetTester tester) => [
  for (final c in tester.widgetList<Checkbox>(find.byType(Checkbox))) c.value,
];

void main() {
  testWidgets('s22: participants A–Z as checkboxes, Check all re-checks', (
    tester,
  ) async {
    await _pump(tester);

    final names = [
      for (final r in tester.widgetList<TikumUserRow>(
        find.byType(TikumUserRow),
      ))
        r.name,
    ];
    expect(names, hasLength(6));
    final sorted = [...names]
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    expect(names, sorted);

    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();
    expect(_checks(tester).first, isFalse);

    // Anywhere on the row ticks it, not only the box.
    await tester.tap(find.text(names.first));
    await tester.pump();
    expect(_checks(tester).first, isTrue);
    await tester.tap(find.text(names[1]));
    await tester.pump();
    expect(_checks(tester)[1], isFalse);

    await tester.tap(find.text('Check all'));
    await tester.pump();
    expect(_checks(tester), everyElement(isTrue));
  });

  // The record is the one on the person's profile, checked or not.
  testWidgets('s22: every row keeps its record when unchecked', (tester) async {
    await _pump(tester);

    List<String?> records() => [
      for (final r in tester.widgetList<TikumUserRow>(
        find.byType(TikumUserRow),
      ))
        r.subtitle,
    ];
    final before = records();
    expect(before, contains(startsWith('Attended ')));
    for (var i = 0; i < before.length; i++) {
      await tester.ensureVisible(find.byType(Checkbox).at(i));
      await tester.tap(find.byType(Checkbox).at(i));
      await tester.pump();
    }
    expect(_checks(tester), everyElement(isFalse));
    expect(records(), before);
  });

  // s22 ended on Fri 7 Nov, 22:00; attendance stays open for 48 hours.
  testWidgets('s22: says until when it can change, and saves', (tester) async {
    await _pump(tester);

    expect(find.textContaining('until Sun 9 Nov, 22:00.'), findsOneWidget);
    await tester.tap(find.text('Save attendance'));
    await tester.pumpAndSettle();
    expect(find.text('Attendance saved'), findsOneWidget);
  });
}
