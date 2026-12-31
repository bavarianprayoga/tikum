import 'dart:async' show unawaited;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/widgets/labels.dart' show TikumSectionTitle;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show Scaffold;
import 'package:tikum/core/api/push.dart';
import 'package:tikum/core/widgets/bars.dart' show TikumTabBar;

import 'refresh_app.dart';

void main() {
  // architecture.md § Data freshness: lists load on open, on
  // pull-to-refresh and when the app returns to the foreground.
  testWidgets('pulling Home down loads it again', (tester) async {
    final transport = await pumpHome(tester);
    expect(homeLoads(transport), 1);

    await tester.fling(
      find.byType(Scrollable).first,
      const Offset(0, 500),
      1000,
    );
    await tester.pumpAndSettle();

    expect(homeLoads(transport), 2);
  });

  testWidgets('returning to the foreground loads Home again', (tester) async {
    final transport = await pumpHome(tester);
    expect(homeLoads(transport), 1);

    resume(tester);
    await tester.pumpAndSettle();

    expect(homeLoads(transport), 2);
  });

  // The notification shade and system dialogs only make the app inactive:
  // nothing changed meanwhile.
  testWidgets("closing the notification shade doesn't load Home again", (
    tester,
  ) async {
    final transport = await pumpHome(tester);

    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(homeLoads(transport), 1);
  });

  // The other person accepts or declines from their own phone, so Social →
  // Friends loads friends, requests to me and requests I sent again.
  group('Social → Friends', () {
    Future<RecordingTransport> openFriends(
      WidgetTester tester, {
      PushService? push,
    }) async {
      final transport = await pumpHome(tester, push: push);
      await tester.tap(
        find.descendant(
          of: find.byType(TikumTabBar),
          matching: find.text('Social'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Friends'));
      await tester.pumpAndSettle();
      expect(find.text('Sent requests'), findsOneWidget);
      expect(
        find.descendant(
          of: find.widgetWithText(TikumSectionTitle, 'Sent requests'),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );
      return transport;
    }

    void expectReloaded(RecordingTransport t, (int, int, int) before) {
      final (friends, requests, sent) = before;
      expect(t.friendLoads, (friends + 1, requests + 1, sent + 1));
    }

    testWidgets('loads the friend lists again when pulled down', (
      tester,
    ) async {
      final transport = await openFriends(tester);
      final before = transport.friendLoads;
      await pullDown(tester);
      expectReloaded(transport, before);
    });

    testWidgets('loads them again when the app returns to the foreground', (
      tester,
    ) async {
      final transport = await openFriends(tester);
      final before = transport.friendLoads;
      resume(tester);
      await tester.pumpAndSettle();
      expectReloaded(transport, before);
    });

    testWidgets('loads them again when a friend_accepted push arrives', (
      tester,
    ) async {
      final push = FakePush();
      final transport = await openFriends(tester, push: push);
      final before = transport.friendLoads;
      push.show(
        const PushMessage(
          title: 'Lina accepted your friend request',
          data: {'type': 'friend_accepted'},
        ),
      );
      await tester.pumpAndSettle();
      expectReloaded(transport, before);
    });
  });

  // BB-01-08: the Discover lists load again too.
  group('a category list', () {
    Future<RecordingTransport> openSports(WidgetTester tester) async {
      final transport = await pumpHome(tester);
      await openDiscover(tester);
      await tester.tap(find.text('Sports'));
      await tester.pumpAndSettle();
      expect(searches(transport), 1);
      return transport;
    }

    testWidgets('loads again when pulled down', (tester) async {
      final transport = await openSports(tester);
      await pullDown(tester);
      expect(searches(transport), 2);
    });

    testWidgets('loads again when the app returns to the foreground', (
      tester,
    ) async {
      final transport = await openSports(tester);
      resume(tester);
      await tester.pumpAndSettle();
      expect(searches(transport), 2);
    });

    testWidgets('loads again when reopened', (tester) async {
      final transport = await openSports(tester);
      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sports'));
      await tester.pumpAndSettle();
      expect(searches(transport), 2);
    });
  });

  testWidgets('search results load again when pulled down', (tester) async {
    final transport = await pumpHome(tester);
    await openDiscover(tester);
    await tester.enterText(find.byType(EditableText), 'badminton');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(searches(transport), 1);

    await pullDown(tester);
    expect(searches(transport), 2);
  });

  // BB-05-04: the host's session page keeps its participants, so
  // Participants and Mark attendance load them again each time they open.
  for (final (id, card) in [
    ('s19', "Who's going"),
    // s1 is under way at the sample "now", so attendance is open.
    ('s1', 'Mark attendance'),
  ]) {
    testWidgets('$card loads the participants each time it opens', (
      tester,
    ) async {
      final transport = await pumpHome(tester);
      final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
      int loads() => transport.paths
          .where((p) => p == '/sessions/$id/participants')
          .length;

      unawaited(router.push('/session/$id'));
      await tester.pumpAndSettle();
      final onPage = loads();
      expect(onPage, 1);

      for (var opens = 1; opens <= 2; opens++) {
        await tester.tap(find.text(card));
        await tester.pumpAndSettle();
        expect(loads(), onPage + opens);
        router.pop();
        await tester.pumpAndSettle();
      }
    });
  }

  // Closing the session drops its participants, also after Invite friends
  // (which reads them).
  testWidgets('reopening a hosted session loads its participants again', (
    tester,
  ) async {
    final transport = await pumpHome(tester);
    final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
    int loads() =>
        transport.paths.where((p) => p == '/sessions/s19/participants').length;

    unawaited(router.push('/session/s19'));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Who's going"));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Invite friends'));
    await tester.pumpAndSettle();
    final before = loads();

    for (var i = 0; i < 3; i++) {
      router.pop();
      await tester.pumpAndSettle();
    }
    unawaited(router.push('/session/s19'));
    await tester.pumpAndSettle();
    expect(loads(), before + 1);
  });
}
