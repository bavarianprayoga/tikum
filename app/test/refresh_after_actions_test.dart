import 'dart:async' show Completer, unawaited;

import 'package:flutter/services.dart' show MethodCall, StandardMethodCodec;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show Scaffold, SnackBar;
import 'package:tikum/core/api/push.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/main.dart';

import 'refresh_app.dart';

void main() {
  // architecture.md § Data freshness: lists load on open, on
  // pull-to-refresh and when the app returns to the foreground.
  // An invitation changes only who is invited, which Invite friends shows by
  // itself until it closes.
  group('Invite friends', () {
    const participants = '/sessions/s19/participants';
    final invite = find.text('Invite');
    final invited = find.text('Invited');

    Future<RecordingTransport> open(WidgetTester tester) async {
      final transport = await pumpHome(tester);
      final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
      unawaited(router.push('/session/s19'));
      await tester.pumpAndSettle();
      await tester.tap(find.text("Who's going"));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Invite friends'));
      await tester.pumpAndSettle();
      expect(invite, findsNWidgets(5));
      transport.paths.clear();
      return transport;
    }

    Future<void> inviteAll(WidgetTester tester) async {
      while (invite.evaluate().isNotEmpty) {
        await tester.ensureVisible(invite.first);
        await tester.tap(invite.first);
        await tester.pumpAndSettle();
      }
    }

    Future<void> swipeBack(WidgetTester tester) async {
      for (final (method, progress) in [
        ('startBackGesture', 0.0),
        ('updateBackGestureProgress', 0.5),
        ('commitBackGesture', 0.5),
      ]) {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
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
        await tester.pump();
      }
    }

    for (final (how, leave) in <(String, Future<void> Function(WidgetTester))>[
      ('its back button', (t) => t.tap(find.bySemanticsLabel('Back').last)),
      ('the system back', (t) => t.binding.handlePopRoute()),
      ('a back swipe', swipeBack),
    ]) {
      testWidgets('loads the participants once, when $how closes it', (
        tester,
      ) async {
        final transport = await open(tester);

        await inviteAll(tester);
        expect(transport.posts, List.filled(5, '/sessions/s19/invitations'));
        expect(transport.paths, isEmpty);
        expect(invited, findsNWidgets(5));

        await leave(tester);
        await tester.pumpAndSettle();
        expect(invited, findsNothing);
        expect(transport.paths, [participants]);

        await tester.tap(find.text('Invite friends'));
        await tester.pumpAndSettle();
        expect(invited, findsNWidgets(5));
        expect(invite, findsNothing);
      });
    }

    testWidgets('loads nothing when it closes without an invitation', (
      tester,
    ) async {
      final transport = await open(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(invite, findsNothing);
      expect(transport.paths, isEmpty);
    });

    testWidgets('closed before the answer, still shows Invited next time', (
      tester,
    ) async {
      final transport = await open(tester);
      final answer = transport.answerPosts = Completer<void>();
      await tester.tap(invite.first);
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      answer.complete();
      await tester.pumpAndSettle();
      expect(transport.paths, [participants]);

      await tester.tap(find.text('Invite friends'));
      await tester.pumpAndSettle();
      expect(invited, findsOneWidget);
      expect(invite, findsNWidgets(4));
    });

    testWidgets('loads the session again when an invitation is refused', (
      tester,
    ) async {
      final transport = await open(tester);
      // Cancelled on another phone.
      await transport.backend.handle(
        'POST',
        '/sessions/s19/cancel',
        body: {'reason': 'Not enough people'},
      );
      await tester.tap(invite.first);
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsOneWidget);
      expect(invited, findsNothing);
      expect(
        transport.paths,
        containsAll(<String>['/sessions/s19', participants]),
      );
    });
  });

  // architecture.md § Data freshness: the user's own actions reload the
  // lists they change.
  group("the user's own action", () {
    ProviderContainer container(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(TikumApp)));

    // Joining and leaving add me to the session chat or take me out. A
    // refused join reloads the lists too.
    testWidgets('on a session loads Messages and Me again', (tester) async {
      final transport = await pumpHome(tester);
      await openTab(tester, 'Social');
      final active = chatLoads(transport, 'active');
      final me = loads(transport, '/me');

      try {
        await container(tester).read(sessionActionsProvider).join('s1');
      } on TikumApiException {
        // Refused or not, the lists load again.
      }
      await tester.pumpAndSettle();

      expect(chatLoads(transport, 'active'), active + 1);
      expect(loads(transport, '/me'), me + 1);
    });

    // Cancelling archives the session chat.
    testWidgets('as the host loads Messages again', (tester) async {
      final transport = await pumpHome(tester);
      await openTab(tester, 'Social');
      final active = chatLoads(transport, 'active');

      await container(tester)
          .read(hostActionsProvider)
          .cancel('s19', 'Not enough people');
      await tester.pumpAndSettle();

      expect(chatLoads(transport, 'active'), active + 1);
    });

    // A block leaves the other's sessions out of search both ways.
    testWidgets('blocking someone loads the search results again', (
      tester,
    ) async {
      final transport = await pumpHome(tester);
      await openDiscover(tester);
      await tester.enterText(find.byType(EditableText), 'badminton');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(searches(transport), 1);

      await container(tester).read(socialActionsProvider).block('u-tika');
      await tester.pumpAndSettle();

      expect(searches(transport), 2);
    });
  });

  // architecture.md § Push notifications, Foreground: a push in the
  // foreground loads the lists of its area again.
  group('a push in the foreground', () {
    testWidgets('a message push loads Messages and Message requests again', (
      tester,
    ) async {
      final push = FakePush();
      final transport = await pumpHome(tester, push: push);
      await openTab(tester, 'Social');
      final active = chatLoads(transport, 'active');
      final requests = chatLoads(transport, 'requests');
      expect(requests, greaterThan(0));

      // A message request's first message is a `message` push too.
      push.show(
        const PushMessage(
          title: 'Kevin',
          body: 'Kevin wants to send you a message',
          data: {
            'type': 'message',
            'chat_room_id': 'c-new',
            'message_id': 'm-new',
          },
        ),
      );
      await tester.pumpAndSettle(const Duration(seconds: 5));

      expect(chatLoads(transport, 'active'), greaterThan(active));
      expect(chatLoads(transport, 'requests'), greaterThan(requests));
    });

    testWidgets('a session push loads Home and Sessions again', (tester) async {
      final push = FakePush();
      final transport = await pumpHome(tester, push: push);
      await openTab(tester, 'Sessions');
      final home = homeLoads(transport);
      final mine = loads(transport, '/me/sessions');

      push.show(
        const PushMessage(
          title: 'Board Game Night',
          body: 'Your request to join was approved.',
          data: {
            'type': 'request_approved',
            'notification_id': 'n-new',
            'session_id': 's1',
          },
        ),
      );
      await tester.pumpAndSettle(const Duration(seconds: 5));

      // Sessions, on screen, loads at once; Home when it's shown again.
      expect(loads(transport, '/me/sessions'), greaterThan(mine));
      await openTab(tester, 'Home');
      expect(homeLoads(transport), home + 1);
    });

    // No banner shows on the session's own page, so the page loads again
    // instead.
    testWidgets('a push for the open session loads its page again', (
      tester,
    ) async {
      final push = FakePush();
      final transport = await pumpHome(tester, push: push);
      final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
      unawaited(router.push('/session/s19'));
      await tester.pumpAndSettle();
      final page = loads(transport, '/sessions/s19');

      push.show(
        const PushMessage(
          title: 'Coffee Cupping',
          body: 'Nadia asked to join.',
          data: {
            'type': 'join_request',
            'notification_id': 'n-new',
            'session_id': 's19',
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Nadia asked to join.'), findsNothing);
      expect(loads(transport, '/sessions/s19'), page + 1);
    });
  });
}
