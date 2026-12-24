import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/models/models.dart'
    show ParticipantEntry, SessionParticipants;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/rows.dart';
import 'package:tikum/features/participants/mark_attendance_screen.dart';

TikumApi _testApi() => TikumApi(
  backend: SampleBackend(
    loadAsset: (key) async => File(key).readAsStringSync(),
  ),
);

List<bool?> _checks(WidgetTester tester) => [
  for (final c in tester.widgetList<Checkbox>(find.byType(Checkbox))) c.value,
];

void main() {
  testWidgets('s22: participants A–Z as checkboxes, Check all re-checks', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(_testApi())],
        child: MaterialApp(
          theme: tikumTheme(),
          home: const MarkAttendanceScreen(sessionId: 's22'),
        ),
      ),
    );
    await tester.pumpAndSettle();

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

  testWidgets('s22 marked before: a saved no-show changes nothing, and a saved '
      '"came" would turn into a no-show', (tester) async {
    final api = _testApi();
    final json = await api.get('/sessions/s22/participants');
    final people = SessionParticipants.fromJson(
      json as Map<String, Object?>,
      sessionId: 's22',
    ).joined.where((e) => !e.isHost).toList();
    final [came, noShow] = [
      for (final e in people)
        if (e.user.attendedCount! > 0) e,
    ].take(2).toList();
    await api.put(
      '/sessions/s22/attendance',
      body: {
        'attendance': [
          {'user_id': came.id, 'attended': true},
          {'user_id': noShow.id, 'attended': false},
        ],
      },
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(api)],
        child: MaterialApp(
          theme: tikumTheme(),
          home: const MarkAttendanceScreen(sessionId: 's22'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    String subtitleOf(ParticipantEntry e) => tester
        .widgetList<TikumUserRow>(find.byType(TikumUserRow))
        .firstWhere((r) => r.name == e.user.name)
        .subtitle!;

    expect(subtitleOf(noShow), noShow.subtitle);
    await tester.ensureVisible(find.text(came.user.name));
    await tester.tap(find.text(came.user.name));
    await tester.pump();
    final attended = came.user.attendedCount!;
    final recorded = came.user.recordedCount!;
    expect(
      subtitleOf(came),
      'Attended $attended of $recorded, will be ${attended - 1} of $recorded',
    );
  });
}
