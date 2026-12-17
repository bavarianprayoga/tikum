import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/models/models.dart'
    show Friendship, ProfileSummary, UserListEntry;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/skeleton.dart';
import 'package:tikum/features/users/add_friends_screen.dart';

const _raka = UserListEntry(
  user: ProfileSummary(id: 'u-raka', name: 'Raka Pratama', username: 'raka'),
);
const _dita = UserListEntry(
  user: ProfileSummary(id: 'u-dita', name: 'Dita Wulandari', username: 'dita'),
);

/// What the fake POST /friends does: counts calls, waits for [gate], then
/// answers or fails.
class _Social {
  int sends = 0;
  final gate = Completer<void>();
  bool fail = false;
}

class _FakeSocialActions extends SocialActions {
  _FakeSocialActions(super.ref, this.control);

  final _Social control;

  @override
  Future<Friendship> sendFriendRequest(String userId) async {
    control.sends++;
    await control.gate.future;
    if (control.fail) {
      throw const TikumApiException(409, 'Could not send the request');
    }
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
          (ref) => _FakeSocialActions(ref, social),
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

/// The rendered opacity of the search results.
double _resultsOpacity(WidgetTester tester) => tester
    .widget<FadeTransition>(
      find
          .descendant(
            of: find.byKey(const ValueKey('search-results')),
            matching: find.byType(FadeTransition),
          )
          .first,
    )
    .opacity
    .value;

void main() {
  group('Add friends motion', () {
    testWidgets('Add turns into Requested immediately and is not tappable '
        'twice', (tester) async {
      final social = _Social();
      await _pumpScreen(
        tester,
        social: social,
        suggestions: const [_raka],
        search: (_) => const [],
      );

      await tester.tap(find.text('Add'));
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
      expect(find.text('Add'), findsNothing);
      expect(find.text('Friend request sent'), findsOneWidget);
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

    testWidgets('previous results stay visible at 50% while loading, then '
        'crossfade', (tester) async {
      final answers = <String, Completer<List<UserListEntry>>>{};
      await _pumpScreen(
        tester,
        social: _Social()..gate.complete(),
        search: (text) => (answers[text] = Completer()).future,
      );
      final field = find.byType(EditableText);

      // The first search has nothing to keep: the skeleton shows.
      await tester.enterText(field, 'ra');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      expect(find.byType(TikumRowsSkeleton), findsOneWidget);
      answers['ra']!.complete(const [_raka]);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Raka Pratama'), findsOneWidget);
      expect(_resultsOpacity(tester), 1);

      // The next search keeps Raka on screen, dimmed, under a 2 px bar.
      await tester.enterText(field, 'di');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Raka Pratama'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      final bar = find.byType(LinearProgressIndicator);
      expect(bar, findsOneWidget);
      expect(tester.getSize(bar).height, 2);
      expect(_resultsOpacity(tester), closeTo(0.5, 0.01));

      // The answer crossfades in.
      answers['di']!.complete(const [_dita]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.text('Raka Pratama'), findsOneWidget);
      expect(find.text('Dita Wulandari'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);

      await tester.pumpAndSettle();
      expect(find.text('Raka Pratama'), findsNothing);
      expect(find.text('Dita Wulandari'), findsOneWidget);
      expect(_resultsOpacity(tester), 1);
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

      await tester.tap(find.text('Add'));
      await tester.pump();
      expect(find.text('Requested'), findsOneWidget);

      social.gate.complete();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Add'), findsOneWidget);
      expect(find.text('Requested'), findsNothing);
      expect(find.text('Could not send the request'), findsOneWidget);
      await _dismissToast(tester);
    });
  });
}
