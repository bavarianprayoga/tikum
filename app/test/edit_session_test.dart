import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/models/models.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/features/sessions/edit_session_screen.dart';
import 'package:tikum/features/sessions/host_pickers.dart';

import 'test_app.dart';

const _newSessionHint = 'This change creates a new session';

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(TikumTextField, label),
  matching: find.byType(TextField),
);

Future<TikumApi> _pumpEdit(
  WidgetTester tester,
  String sessionId, {
  TikumApi? api,
}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final a = api ?? fileBackedApi();
  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiProvider.overrideWithValue(a)],
      child: MaterialApp(
        navigatorKey: navigator,
        theme: tikumTheme(),
        home: const Scaffold(),
      ),
    ),
  );
  // Pushed over a page, as from the session page: a save closes it, and
  // its toast shows on that page.
  unawaited(
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => EditSessionScreen(sessionId: sessionId),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return a;
}

Future<void> _type(WidgetTester tester, String label, String text) async {
  await tester.enterText(_field(label), text);
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.text('Save changes'));
  await tester.pumpAndSettle();
}

Future<Session> _get(TikumApi api, String id) async =>
    Session.fromJson(asJson(await api.get('/sessions/$id')));

void main() {
  // s19 Coffee Cupping: per person Rp60k, 4–6 people, 1 reserved, 4 joined.
  group(
    'important changes go through "Move Coffee Cupping to a new session?"',
    () {
      for (final (change, label, value) in const [
        ('raising the price', 'Price per person', '70000'),
        ('lowering the maximum', 'Max people', '5'),
        ('raising the minimum', 'Min people', '5'),
        ('lowering the reserved spots', 'Reserved spots', '0'),
      ]) {
        testWidgets(change, (tester) async {
          final api = await _pumpEdit(tester, 's19');
          await _type(tester, label, value);
          expect(find.text(_newSessionHint), findsOneWidget);

          await _save(tester);
          expect(
            find.text('Move Coffee Cupping to a new session?'),
            findsOneWidget,
          );
          await tester.tap(find.text('Create new session'));
          await tester.pumpAndSettle();

          expect(
            find.text('New session created. We invited everyone who joined.'),
            findsOneWidget,
          );
          final old = await _get(api, 's19');
          expect(old.status, 'rescheduled');
          final created = await _get(api, old.rescheduledTo!.id);
          expect(
            [
              created.feeAmount,
              created.minParticipants,
              created.maxParticipants,
              created.reservedSlots,
            ],
            switch (label) {
              'Price per person' => [70000, 4, 6, 1],
              'Max people' => [60000, 4, 5, 1],
              'Min people' => [60000, 5, 6, 1],
              _ => [60000, 4, 6, 0],
            },
          );
        });
      }
    },
  );

  // s19's deadline is 1 hour before the start; 24 hours moves it earlier
  // (sessions.md § Published sessions).
  testWidgets('an earlier deadline creates a new session', (tester) async {
    final api = await _pumpEdit(tester, 's19');
    // The deadline sits under More options, folded.
    await tester.ensureVisible(find.text('More options'));
    await tester.tap(find.text('More options'));
    await tester.pumpAndSettle();
    final field = find.widgetWithText(HostPickerField, 'Confirmation deadline');
    await tester.ensureVisible(field);
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.tap(find.text('24 hours before start'));
    await tester.pumpAndSettle();
    expect(find.text(_newSessionHint), findsOneWidget);

    await _save(tester);
    await tester.tap(find.text('Create new session'));
    await tester.pumpAndSettle();

    final old = await _get(api, 's19');
    expect(old.status, 'rescheduled');
    final created = await _get(api, old.rescheduledTo!.id);
    expect(
      created.confirmationDeadline,
      created.startTime.subtract(const Duration(hours: 24)),
    );
  });

  // The session is live, so a stray back tap must not lose the edits
  // (app-structure.md § Edit session).
  testWidgets(
    'back with unsaved edits asks "Discard changes to Coffee Cupping?"',
    (tester) async {
      tester.view.physicalSize = const Size(1236, 2751);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [apiProvider.overrideWithValue(fileBackedApi())],
          child: MaterialApp(
            theme: tikumTheme(),
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const EditSessionScreen(sessionId: 's19'),
                  ),
                ),
                child: const Text('Open edit'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open edit'));
      await tester.pumpAndSettle();

      // No edits: back just closes.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Open edit'), findsOneWidget);

      await tester.tap(find.text('Open edit'));
      await tester.pumpAndSettle();
      await _type(tester, 'Session name', 'Coffee Tasting');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Discard changes to Coffee Cupping?'), findsOneWidget);

      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes to Coffee Cupping?'), findsNothing);
      expect(find.text('Coffee Tasting'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('Open edit'), findsOneWidget);
    },
  );

  testWidgets('a lower price, more spots and more reserved save in place', (
    tester,
  ) async {
    final api = await _pumpEdit(tester, 's19');
    await _type(tester, 'Price per person', '50000');
    await _type(tester, 'Max people', '8');
    await _type(tester, 'Reserved spots', '2');
    await _type(tester, 'Min people', '3');
    expect(find.text(_newSessionHint), findsNothing);

    await _save(tester);
    expect(find.text('Move Coffee Cupping to a new session?'), findsNothing);
    expect(
      find.text('Changes saved. We told everyone who joined.'),
      findsOneWidget,
    );
    final s = await _get(api, 's19');
    expect(s.status, 'open');
    expect(
      [s.feeAmount, s.minParticipants, s.maxParticipants, s.reservedSlots],
      [50000, 3, 8, 2],
    );
  });

  testWidgets('switching to Free saves in place', (tester) async {
    final api = await _pumpEdit(tester, 's19');
    await tester.ensureVisible(find.text('Free'));
    await tester.tap(find.text('Free'));
    await tester.pumpAndSettle();

    await _save(tester);
    expect(find.text('Move Coffee Cupping to a new session?'), findsNothing);
    final s = await _get(api, 's19');
    expect(s.isFree, isTrue);
    expect(s.feeAmount, 0);
  });

  testWidgets("the Others activity name saves in place", (tester) async {
    final api = fileBackedApi();
    final created = Session.fromJson(
      asJson(
        await api.post(
          '/sessions',
          body: {
            'name': 'Weekend Camping',
            'category_id': 7,
            'custom_category': 'Camping',
            'area_id': 13,
            'place_name': 'Leo Sport Hall Futsal & Badminton',
            'address': 'Jl. Raya Kby. Lama No.182, Cipulir',
            'start_time': '2025-11-23T19:00:00+07:00',
            'end_time': '2025-11-23T21:00:00+07:00',
            'fee_type': 'free',
            'min_participants': 2,
            'max_participants': 8,
            'privacy': 'open',
          },
        ),
      ),
    );
    await _pumpEdit(tester, created.id, api: api);
    await tester.ensureVisible(_field('Activity'));
    await _type(tester, 'Activity', 'Hiking');

    await _save(tester);
    expect(find.text('Move Weekend Camping to a new session?'), findsNothing);
    expect((await _get(api, created.id)).customCategory, 'Hiking');
  });

  // The same words as Create's (create_test.dart), so a rule reads the same
  // on both.
  group('field checks match the API', () {
    for (final (label, value, error) in [
      ('Min people', '1', 'The minimum must be at least 2.'),
      ('Min people', '', 'The minimum must be at least 2.'),
      ('Max people', '101', 'The maximum is 100.'),
      ('Max people', '', 'Enter the maximum number of people.'),
      ('Price per person', '500', 'Enter a price of at least Rp1.000.'),
      ('Session name', 'x' * 81, 'Use 80 characters or fewer.'),
    ]) {
      testWidgets('$label $value', (tester) async {
        await _pumpEdit(tester, 's19');
        await _type(tester, label, value);
        await _save(tester);
        expect(find.text(error), findsOneWidget);
        expect(
          find.text('Move Coffee Cupping to a new session?'),
          findsNothing,
        );
      });
    }
  });
}
