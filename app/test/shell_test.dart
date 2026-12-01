import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/features/notifications/notifications_screen.dart';
import 'package:tikum/features/users/profile_screen.dart';
import 'package:tikum/main.dart';

/// Pumps the app in the 412x917 Figma frame with semantics on.
Future<void> _pumpApp(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(const TikumApp());
  await tester.pumpAndSettle();
}

Finder _inTabBar(String label) {
  return find.descendant(
    of: find.byType(TikumTabBar),
    matching: find.text(label),
  );
}

Finder _inTopBar(String label) {
  return find.descendant(
    of: find.byType(TikumTopBar),
    matching: find.text(label),
  );
}

void main() {
  testWidgets('starts on Home with the tab bar', (tester) async {
    await _pumpApp(tester);

    expect(find.text('Coming in milestone 2.'), findsOneWidget);
    expect(find.byType(TikumTabBar), findsOneWidget);
    expect(_inTopBar('Home'), findsOneWidget);
  });

  const tabs = [
    ('Discover', 'Coming in milestone 2.'),
    ('Create', 'Coming in milestone 3.'),
    ('Inbox', 'Coming in milestone 4.'),
    ('Sessions', 'Coming in milestone 2.'),
    ('Home', 'Coming in milestone 2.'),
  ];

  for (final (label, body) in tabs) {
    testWidgets('tapping the $label tab shows it', (tester) async {
      await _pumpApp(tester);

      await tester.tap(_inTabBar(label));
      await tester.pumpAndSettle();

      expect(_inTopBar(label), findsOneWidget);
      expect(find.text(body), findsOneWidget);
    });
  }

  testWidgets('bell opens Notifications and Back returns to the open tab', (
    tester,
  ) async {
    await _pumpApp(tester);

    await tester.tap(_inTabBar('Discover'));
    await tester.pumpAndSettle();
    expect(_inTopBar('Discover'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Notifications'));
    await tester.pumpAndSettle();
    expect(find.byType(NotificationsScreen), findsOneWidget);
    expect(find.text('Coming in milestone 5.'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(NotificationsScreen), findsNothing);
    expect(_inTopBar('Discover'), findsOneWidget);
  });

  testWidgets('avatar opens Profile', (tester) async {
    await _pumpApp(tester);

    await tester.tap(find.bySemanticsLabel('Profile'));
    await tester.pumpAndSettle();

    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(find.text('Coming in milestone 5.'), findsOneWidget);
  });
}
