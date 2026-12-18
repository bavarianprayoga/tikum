import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show MethodCall, StandardMethodCodec;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/features/discover/browse_session_card.dart';
import 'package:tikum/features/notifications/notifications_screen.dart';
import 'package:tikum/features/sessions/session_detail_screen.dart';
import 'package:tikum/features/users/profile_screen.dart';

import 'test_app.dart';

const _greeting = 'Good evening, Alvin';

Finder _inTabBar(String label) {
  return find.descendant(
    of: find.byType(TikumTabBar),
    matching: find.text(label),
  );
}

/// The scale of the dot on tab [label]: 1 shown, 0 hidden.
double _dotScale(WidgetTester tester, String label) {
  final tab = find.ancestor(
    of: _inTabBar(label),
    matching: find.byType(InkWell),
  );
  return tester
      .widget<AnimatedScale>(
        find.descendant(of: tab, matching: find.byType(AnimatedScale)),
      )
      .scale;
}

Finder _inTopBar(String label) {
  return find.descendant(
    of: find.byType(TikumTopBar),
    matching: find.text(label),
  );
}

Future<void> _sendBackGesture(
  WidgetTester tester,
  String method, [
  double progress = 0,
]) => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
  'flutter/backgesture',
  const StandardMethodCodec().encodeMethodCall(
    MethodCall(method, {
      'touchOffset': <double>[400, 300],
      'progress': progress,
      'swipeEdge': 1,
    }),
  ),
  (_) {},
);

/// Android's predictive back: a back swipe from the right edge, held at
/// half way.
Future<void> _holdBack(WidgetTester tester) async {
  await _sendBackGesture(tester, 'startBackGesture');
  await _sendBackGesture(tester, 'updateBackGestureProgress', 0.5);
  await tester.pump();
}

Future<void> _releaseBack(WidgetTester tester) async {
  await _sendBackGesture(tester, 'commitBackGesture');
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Home keeps its scroll offset across details and bottom tabs', (
    tester,
  ) async {
    await pumpTikumApp(tester);
    final list = find.byKey(const PageStorageKey('home-feed'));
    double offset() => tester
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)).first,
        )
        .position
        .pixels;

    await tester.drag(list, const Offset(0, -520));
    await tester.pumpAndSettle();
    final before = offset();
    expect(before, greaterThan(0));
    await tester.tap(find.byType(BrowseSessionCard).hitTestable().first);
    await tester.pumpAndSettle();
    expect(find.byType(SessionDetailScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(offset(), closeTo(before, 0.01));
    await tester.tap(_inTabBar('Discover'));
    await tester.pumpAndSettle();
    expect(list, findsNothing);
    await tester.tap(_inTabBar('Home'));
    await tester.pumpAndSettle();
    expect(offset(), closeTo(before, 0.01));
  });

  testWidgets('starts on Home with the tab bar', (tester) async {
    await pumpTikumApp(tester);

    expect(find.text('Happening now'), findsOneWidget);
    expect(find.byType(TikumTabBar), findsOneWidget);
    expect(_inTopBar(_greeting), findsOneWidget);
  });

  testWidgets("the Home profile icon shows Me's photo", (tester) async {
    const photo = 'https://example.com/u-alvin.jpg';
    final api = TikumApi(
      backend: SampleBackend(
        loadAsset: (key) async {
          final text = File(key).readAsStringSync();
          if (!key.endsWith('/me.json')) return text;
          return jsonEncode({
            ...jsonDecode(text) as Map<String, Object?>,
            'photo_path': photo,
          });
        },
      ),
    );
    await pumpTikumApp(tester, api: api);

    final image = tester.widget<Image>(
      find.descendant(
        of: find.byType(TikumTopBar),
        matching: find.byType(Image),
      ),
    );
    expect((image.image as NetworkImage).url, photo);
  });

  // (tab, top-bar title, text in the body)
  const tabs = [
    ('Discover', 'Discover', 'Browse categories'),
    ('Social', 'Social', 'Search chats'),
    ('Sessions', 'Sessions', 'Today'),
    ('Home', _greeting, 'Happening now'),
  ];

  // objects.md § Me: the Home dot is an unread notification; the Social
  // count is the unread chats plus the message requests.
  testWidgets("the Home dot and Social count follow Me's badge counts", (
    tester,
  ) async {
    await pumpTikumApp(tester);
    final me = await ProviderScope.containerOf(
      tester.element(find.byType(TikumTabBar)),
    ).read(meProvider.future);
    expect(me.unreadNotificationCount, greaterThan(0));
    expect(me.unreadChatCount, greaterThan(0));

    expect(_dotScale(tester, 'Home'), 1);
    expect(_dotScale(tester, 'Social'), 1);
    expect(_dotScale(tester, 'Discover'), 0);
    expect(_dotScale(tester, 'Sessions'), 0);
    final social = find.ancestor(
      of: _inTabBar('Social'),
      matching: find.byType(InkWell),
    );
    expect(
      find.descendant(
        of: social,
        matching: find.text('${me.unreadChatCount + me.messageRequestCount}'),
      ),
      findsOneWidget,
    );
  });

  // A screen reader hears the dot and counts too, as a chat row says
  // "3 unread".
  testWidgets('a screen reader hears the bell count and tab badges', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpTikumApp(tester);
    final me = await ProviderScope.containerOf(
      tester.element(find.byType(TikumTabBar)),
    ).read(meProvider.future);

    String valueOf(String label) =>
        tester.getSemantics(find.bySemanticsLabel(label)).value;
    expect(valueOf('Notifications'), '${me.unreadNotificationCount} unread');
    expect(valueOf('Home'), 'unread notifications');
    expect(
      valueOf('Social'),
      '${me.unreadChatCount + me.messageRequestCount} unread',
    );
    expect(valueOf('Discover'), isEmpty);
    semantics.dispose();
  });

  testWidgets('the Social count goes once nothing waits', (tester) async {
    Widget bar(int social) => MaterialApp(
      theme: tikumTheme(),
      home: Scaffold(
        bottomNavigationBar: TikumTabBar(
          currentIndex: 0,
          socialCount: social,
          onTap: (_) {},
        ),
      ),
    );
    await tester.pumpWidget(bar(2));
    expect(_dotScale(tester, 'Social'), 1);
    expect(_dotScale(tester, 'Home'), 0);

    await tester.pumpWidget(bar(0));
    await tester.pumpAndSettle();
    expect(_dotScale(tester, 'Social'), 0);
    final semantics = tester.ensureSemantics();
    await tester.pump();
    expect(tester.getSemantics(find.bySemanticsLabel('Social')).value, isEmpty);
    semantics.dispose();
  });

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

  // The category has no background of its own: shrunk by the gesture, it
  // showed Discover through it.
  testWidgets('holding back on a category keeps Discover hidden', (
    tester,
  ) async {
    await pumpTikumApp(tester);
    await tester.tap(_inTabBar('Discover'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sports'));
    await tester.pumpAndSettle();

    await _holdBack(tester);
    expect(find.text('Browse categories'), findsNothing);

    await _releaseBack(tester);
    expect(_inTopBar('Discover'), findsOneWidget);
  });

  // The category under the session took the gesture: both closed.
  testWidgets('a back gesture on a session from a category returns to it', (
    tester,
  ) async {
    await pumpTikumApp(tester);
    await tester.tap(_inTabBar('Discover'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sports'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BrowseSessionCard).first);
    await tester.pumpAndSettle();

    await _holdBack(tester);
    await _releaseBack(tester);

    expect(find.byType(SessionDetailScreen), findsNothing);
    expect(_inTopBar('Sports'), findsOneWidget);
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
