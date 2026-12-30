import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/models/models.dart'
    show Friendship, ProfileSummary, Relationship, UserListEntry;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/features/users/add_friends_screen.dart';

const _raka = UserListEntry(
  user: ProfileSummary(id: 'u-raka', name: 'Raka Pratama', username: 'raka'),
);
const _rakaRequested = UserListEntry(
  user: ProfileSummary(
    id: 'u-raka',
    name: 'Raka Pratama',
    username: 'raka',
    relationship: Relationship.requestSent,
  ),
  friendshipId: 'f-u-raka',
);
const _sari = UserListEntry(
  user: ProfileSummary(id: 'u-sari', name: 'Sari Dewi', username: 'sari'),
);

/// What the fake POST /friends does: counts calls, waits for [gate], then
/// answers or fails.
class _Social {
  int sends = 0;
  final gate = Completer<void>();
  bool fail = false;
  bool sent = false;
}

class _FakeSocialActions extends SocialActions {
  _FakeSocialActions(super.ref, this.control, this.reloadSearch);

  final _Social control;
  final void Function() reloadSearch;

  @override
  Future<Friendship> sendFriendRequest(String userId) async {
    control.sends++;
    await control.gate.future;
    if (control.fail) {
      throw const TikumApiException(409, 'Could not send the request');
    }
    control.sent = true;
    reloadSearch();
    return Friendship(
      id: 'f-$userId',
      status: 'pending',
      direction: 'outgoing',
      user: _raka.user,
      createdAt: DateTime(2026, 12, 10),
    );
  }
}

Future<void> _pumpScreen(
  WidgetTester tester, {
  required _Social social,
  List<UserListEntry> suggestions = const [],
  required FutureOr<List<UserListEntry>> Function(String text) search,
}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    routes: [GoRoute(path: '/', builder: (_, _) => const AddFriendsScreen())],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        friendSuggestionsProvider.overrideWith((ref) async => suggestions),
        userSearchProvider.overrideWith((ref, text) => search(text)),
        outgoingFriendRequestsProvider.overrideWithBuild(
          (ref, _) async => const <Friendship>[],
        ),
        friendRequestsProvider.overrideWithBuild(
          (ref, _) async => const <Friendship>[],
        ),
        socialActionsProvider.overrideWith(
          (ref) => _FakeSocialActions(
            ref,
            social,
            () => ref.invalidate(userSearchProvider),
          ),
        ),
      ],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

/// Lets the toast hide so no timer outlives the test.
Future<void> _dismissToast(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

void main() {
  group('Add friends motion', () {
    testWidgets('Add turns into Requested immediately and is not tappable '
        'twice', (tester) async {
      final social = _Social();
      await _pumpScreen(
        tester,
        social: social,
        search: (_) => [social.sent ? _rakaRequested : _raka],
      );
      await tester.enterText(find.byType(EditableText), 'raka');
      await tester.pumpAndSettle(peopleSearchWait);

      await tester.tap(find.text('Add friend'));
      await tester.pump();
      // Before the API answers.
      expect(find.text('Requested'), findsOneWidget);
      expect(social.sends, 1);

      await tester.tap(find.text('Requested'));
      await tester.pump();
      await tester.tap(find.text('Requested'));
      await tester.pump();
      expect(social.sends, 1);

      social.gate.complete();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Requested'), findsOneWidget);
      expect(find.text('Add friend'), findsNothing);
      expect(find.text('Friend request sent'), findsOneWidget);
      await _dismissToast(tester);
    });

    // One app-wide flag dropped the second tap, and its row went back to Add.
    testWidgets('two people added right after each other both get a request', (
      tester,
    ) async {
      final social = _Social();
      await _pumpScreen(
        tester,
        social: social,
        suggestions: const [_raka, _sari],
        search: (_) => const [],
      );

      for (final person in [_raka, _sari]) {
        await tester.tap(
          find.descendant(
            of: find.byKey(ValueKey('person-${person.id}')),
            matching: find.text('Add friend'),
          ),
        );
        await tester.pump();
      }
      expect(social.sends, 2);
      expect(find.text('Requested'), findsNWidgets(2));

      social.gate.complete();
      await tester.pumpAndSettle();
      await _dismissToast(tester);
    });

    testWidgets('search waits 300 ms after the last keystroke', (tester) async {
      final queries = <String>[];
      await _pumpScreen(
        tester,
        social: _Social()..gate.complete(),
        search: (text) {
          queries.add(text);
          return const [_raka];
        },
      );

      final field = find.byType(EditableText);
      for (final text in ['r', 'ra', 'rak', 'raka']) {
        await tester.enterText(field, text);
        await tester.pump(const Duration(milliseconds: 100));
      }
      // 100 ms after the last keystroke.
      expect(queries, isEmpty);

      await tester.pump(const Duration(milliseconds: 150));
      expect(queries, isEmpty);

      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(queries, ['raka']);

      await tester.pumpAndSettle();
      expect(find.text('Raka Pratama'), findsOneWidget);
      expect(queries, ['raka']);
    });

    testWidgets('failed Add returns the button to Add with the error toast', (
      tester,
    ) async {
      final social = _Social()..fail = true;
      await _pumpScreen(
        tester,
        social: social,
        suggestions: const [_raka],
        search: (_) => const [],
      );

      await tester.tap(find.text('Add friend'));
      await tester.pump();
      expect(find.text('Requested'), findsOneWidget);

      social.gate.complete();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Add friend'), findsOneWidget);
      expect(find.text('Requested'), findsNothing);
      expect(find.text('Could not send the request'), findsOneWidget);
      await _dismissToast(tester);
    });
  });
}
