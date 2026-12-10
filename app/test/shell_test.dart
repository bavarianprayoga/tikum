import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/features/notifications/notifications_screen.dart';
import 'package:tikum/features/users/profile_screen.dart';

import 'test_app.dart';

const _greeting = 'Good evening, Alvin';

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
    await pumpTikumApp(tester);

    expect(find.text('Happening now'), findsOneWidget);
    expect(find.byType(TikumTabBar), findsOneWidget);
    expect(_inTopBar(_greeting), findsOneWidget);
  });

  // (tab, top-bar title, text in the body)
  const tabs = [
    ('Discover', 'Discover', 'Browse categories'),
    ('Social', 'Social', 'Search chats'),
    ('Sessions', 'Sessions', 'Today'),
    ('Home', _greeting, 'Happening now'),
  ];

  testWidgets('tapping the Create tab opens the create entry sheet', (
    tester,
  ) async {
    await pumpTikumApp(tester);

    await tester.tap(_inTabBar('Create'));
    await tester.pumpAndSettle();

    expect(find.text('New session'), findsOneWidget);
    expect(find.text('Drafts'), findsOneWidget);
  });

  for (final (label, title, body) in tabs) {
    testWidgets('tapping the $label tab shows it', (tester) async {
      await pumpTikumApp(tester);

      await tester.tap(_inTabBar(label));
      await tester.pumpAndSettle();

      expect(_inTopBar(title), findsOneWidget);
      expect(find.text(body), findsOneWidget);
    });
  }

  testWidgets('a category opens with its name and back returns to Discover', (
    tester,
  ) async {
    await pumpTikumApp(tester);

    await tester.tap(_inTabBar('Discover'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sports'));
    await tester.pumpAndSettle();
    expect(_inTopBar('Sports'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    expect(_inTopBar('Discover'), findsOneWidget);
    expect(find.text('Browse categories'), findsOneWidget);
  });

  testWidgets('bell opens Notifications and Back returns to Home', (
    tester,
  ) async {
    await pumpTikumApp(tester);

    await tester.tap(find.bySemanticsLabel('Notifications'));
    await tester.pumpAndSettle();
    expect(find.byType(NotificationsScreen), findsOneWidget);
    expect(find.text('Needs your action'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(NotificationsScreen), findsNothing);
    expect(_inTopBar(_greeting), findsOneWidget);
  });

  // Figma 5a, 7a, 8a: only Home has Notifications and Profile.
  for (final tab in ['Discover', 'Social', 'Sessions']) {
    testWidgets('the $tab top bar has no bell or avatar', (tester) async {
      await pumpTikumApp(tester);

      await tester.tap(_inTabBar(tab));
      await tester.pumpAndSettle();

      expect(_inTopBar(tab), findsOneWidget);
      expect(find.bySemanticsLabel('Notifications'), findsNothing);
      expect(find.bySemanticsLabel('Profile'), findsNothing);
      expect(
        find.bySemanticsLabel('Past'),
        tab == 'Sessions' ? findsOneWidget : findsNothing,
      );
    });
  }

  // The Past pill is a toggle: a screen reader hears whether it's on.
  testWidgets('the Past pill says whether past sessions are shown', (
    tester,
  ) async {
    await pumpTikumApp(tester);
    await tester.tap(_inTabBar('Sessions'));
    await tester.pumpAndSettle();
    final past = find.bySemanticsLabel('Past');
    expect(
      tester.getSemantics(past),
      matchesSemantics(
        label: 'Past',
        isButton: true,
        hasToggledState: true,
        hasTapAction: true,
      ),
    );

    await tester.tap(past);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(past),
      matchesSemantics(
        label: 'Past',
        isButton: true,
        hasToggledState: true,
        isToggled: true,
        hasTapAction: true,
      ),
    );
  });

  testWidgets('avatar opens Profile', (tester) async {
    await pumpTikumApp(tester);

    await tester.tap(find.bySemanticsLabel('Profile'));
    await tester.pumpAndSettle();

    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(find.text('Edit profile'), findsOneWidget);
  });
}
