import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/widgets/labels.dart' show TikumSectionTitle;
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/motion_widgets.dart';
import 'package:tikum/core/widgets/rows.dart';
import 'package:tikum/core/widgets/ticket.dart';
import 'package:tikum/features/participants/manage_participants_screen.dart';
import 'package:tikum/features/sessions/session_detail_screen.dart';

import '../test_app.dart';

/// Answers from the sample backend; [holdAnswer] holds every answer to a
/// join request until it completes.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  Completer<void>? holdAnswer;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    final hold = holdAnswer;
    if (hold != null && method == 'PATCH' && path.contains('/participants/')) {
      await hold.future;
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

Future<_Transport> _pump(
  WidgetTester tester,
  Widget home, {
  bool reduced = false,
}) async {
  final backend = fileBackedBackend();
  final transport = _Transport(backend);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: transport),
        ),
      ],
      child: MaterialApp(
        theme: tikumTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return transport;
}

/// Samples [read] over [frames] frames of 16 ms.
Future<List<double>> _sample(
  WidgetTester tester,
  double Function() read, {
  int frames = 60,
}) async {
  final samples = <double>[];
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    samples.add(read());
  }
  return samples;
}

/// Pumps frames until [finder] finds something (at most 40).
Future<void> _pumpUntilFound(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(finder, findsWidgets);
}

final _ticket = find.byType(TikumSessionTicket);

double _ticketTop(WidgetTester tester) => tester.getTopLeft(_ticket).dy;

/// Andre's request row's approve (check) or decline (x) button.
Finder _answerButton(TikumIcons icon) => find.descendant(
  of: find.ancestor(
    of: find.text('Andre Putra'),
    matching: find.byType(TikumUserRow),
  ),
  matching: find.byWidgetPredicate((w) => w is TikumIcon && w.icon == icon),
);

void main() {
  group('detail notices', () {
    testWidgets('answering an invitation folds the notice and the ticket '
        'moves up smoothly', (tester) async {
      await _pump(tester, const SessionDetailScreen(sessionId: 's4'));
      expect(find.text('INVITED'), findsOneWidget);
      final before = _ticketTop(tester);

      await tester.tap(find.text('Accept & join'));
      final tops = await _sample(tester, () => _ticketTop(tester));
      await tester.pumpAndSettle();

      final after = _ticketTop(tester);
      expect(find.text('Leave'), findsOneWidget);
      expect(after, lessThan(before - 1));
      expect(tops.any((y) => y < before - 0.5 && y > after + 0.5), isTrue);
    });

    testWidgets('reduced motion: the ticket jumps', (tester) async {
      await _pump(
        tester,
        const SessionDetailScreen(sessionId: 's4'),
        reduced: true,
      );
      final before = _ticketTop(tester);

      await tester.tap(find.text('Accept & join'));
      final tops = await _sample(tester, () => _ticketTop(tester));
      await tester.pumpAndSettle();

      final after = _ticketTop(tester);
      expect(after, lessThan(before - 1));
      expect(
        tops.every((y) => (y - before).abs() < 0.5 || (y - after).abs() < 0.5),
        isTrue,
      );
    });
  });

  group('manage participants', () {
    testWidgets('approve shows pending, then Approved, then folds; Joined '
        'count rolls to n+1', (tester) async {
      final transport = await _pump(
        tester,
        const ManageParticipantsScreen(sessionId: 's19'),
      );
      expect(find.text('Requests'), findsOneWidget);
      expect(
        find.descendant(
          of: find.widgetWithText(TikumSectionTitle, 'Requests'),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
      expect(find.text('4 of 6 spots taken'), findsOneWidget);

      final answer = Completer<void>();
      transport.holdAnswer = answer;
      await tester.tap(_answerButton(TikumIcons.check));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      // Pending: the row is busy.
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('Andre Putra'),
            matching: find.byType(TikumUserRow),
          ),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(find.text('✓ Approved'), findsNothing);

      transport.holdAnswer = null;
      answer.complete();
      final rolled = find.text('5 of 6 spots taken');
      final joined = find.byWidgetPredicate(
        (w) => w is TikumCountTicker && w.text.endsWith(' spots taken'),
      );
      Finder digit(String d) =>
          find.descendant(of: joined, matching: find.text(d));
      await _pumpUntilFound(tester, digit('5'));
      await tester.pump(const Duration(milliseconds: 50));
      // Mid-roll: only the count's digit rolls, the old one leaving upwards
      // while the new one comes in from below.
      expect(digit('4'), findsOneWidget);
      expect(digit('5'), findsOneWidget);
      expect(
        tester.getTopLeft(digit('5')).dy,
        greaterThan(tester.getTopLeft(digit('4')).dy),
      );
      expect(digit('6'), findsNothing);
      // The answered request is still there, with its answer.
      expect(find.text('✓ Approved'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('✓ Approved'), findsOneWidget);

      await tester.pumpAndSettle();
      expect(find.text('✓ Approved'), findsNothing);
      expect(find.text('Requests'), findsOneWidget);
      expect(
        find.descendant(
          of: find.widgetWithText(TikumSectionTitle, 'Requests'),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );
      expect(find.text('4 of 6 spots taken'), findsNothing);
      expect(rolled, findsOneWidget);
      // Andre is under Joined only.
      expect(find.text('Andre Putra'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Andre Putra')).dy,
        greaterThan(tester.getTopLeft(rolled).dy),
      );
    });

    testWidgets('decline toast unchanged', (tester) async {
      await _pump(tester, const ManageParticipantsScreen(sessionId: 's19'));

      await tester.tap(_answerButton(TikumIcons.x));
      await _pumpUntilFound(tester, find.text('× Declined'));
      expect(find.text("You declined Andre's request"), findsOneWidget);

      await tester.pumpAndSettle();
      expect(find.text('× Declined'), findsNothing);
      expect(find.text('Andre Putra'), findsNothing);
      expect(find.text('Requests'), findsOneWidget);
      expect(
        find.descendant(
          of: find.widgetWithText(TikumSectionTitle, 'Requests'),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );
      expect(find.text("You declined Andre's request"), findsOneWidget);
    });

    testWidgets('reduced motion: the answer stays readable, then the row '
        'goes at once', (tester) async {
      await _pump(
        tester,
        const ManageParticipantsScreen(sessionId: 's19'),
        reduced: true,
      );

      await tester.tap(_answerButton(TikumIcons.check));
      await _pumpUntilFound(tester, find.text('✓ Approved'));
      await _pumpUntilFound(tester, find.text('5 of 6 spots taken'));
      await tester.pump();
      // The count does not roll.
      expect(find.text('4 of 6 spots taken'), findsNothing);

      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('✓ Approved'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(find.text('✓ Approved'), findsNothing);
      expect(find.text('Andre Putra'), findsOneWidget);
    });
  });
}
