import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/models/models.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/ticket.dart';
import 'package:tikum/features/discover/browse_session_card.dart';
import 'package:tikum/features/sessions/my_sessions_screen.dart';

import 'test_app.dart';

void main() {
  testWidgets(
    'session cards separate address and distance without changing facts',
    (tester) async {
      final raw = asJson(await fileBackedApi().get('/sessions/s1'));
      final s = Session.fromJson({
        ...raw,
        'distance_km': 1.8,
        'place_name': 'Kopi · Ruang',
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: tikumTheme(),
          home: Scaffold(
            body: Column(
              children: [BrowseSessionCard(s), SessionRow(s, standalone: true)],
            ),
          ),
        ),
      );
      for (final type in [TikumSessionCard, TikumSessionListRow]) {
        Finder inside(Finder finder) =>
            find.descendant(of: find.byType(type), matching: finder);
        Finder icon(TikumIcons icon) => inside(
          find.byWidgetPredicate((w) => w is TikumIcon && w.icon == icon),
        );
        final address = inside(find.text('Kopi · Ruang, Pondok Aren'));
        final km = inside(find.text('1.8 km'));
        expect(
          tester.getCenter(icon(TikumIcons.pin)).dy,
          closeTo(tester.getCenter(address).dy, 1),
        );
        expect(
          tester.getCenter(icon(TikumIcons.locate)).dy,
          closeTo(tester.getCenter(km).dy, 1),
        );
        expect(
          tester.getTopLeft(km).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(address).dy),
        );
      }
    },
  );

  testWidgets(
    'category has its own row and a two-fact location keeps the dot',
    (tester) async {
      final raw = asJson(await fileBackedApi().get('/sessions/s1'));
      final s = Session.fromJson({...raw, 'distance_km': null});
      await tester.pumpWidget(
        MaterialApp(
          theme: tikumTheme(),
          home: Scaffold(
            body: Column(
              children: [SessionRow(s), SessionRow(s, standalone: true)],
            ),
          ),
        ),
      );
      expect(
        tester.getCenter(find.text(s.categoryLabel)).dy,
        lessThan(tester.getCenter(find.text('Kopi Ruang, Pondok Aren')).dy),
      );
      expect(find.text('Kopi Ruang · Pondok Aren'), findsOneWidget);
    },
  );
}
