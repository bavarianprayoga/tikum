import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/models/models.dart'
    show Friendship, ProfileSummary, UserListEntry;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/features/sessions/session_detail_screen.dart';
import 'package:tikum/features/users/add_friends_screen.dart';
import 'package:tikum/features/users/other_profile_screen.dart';

import '../test_app.dart';

/// Records HapticFeedback calls by type, e.g. "HapticFeedbackType.lightImpact".
List<String> _recordHaptics(WidgetTester tester) {
  final haptics = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'HapticFeedback.vibrate') {
      haptics.add('${call.arguments}');
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return haptics;
}

/// The [TikumButton] element that shows [text] (skipOffstage off, so a
/// label that is fading out still counts).
Element _buttonWith(Finder text) => find
    .ancestor(of: text, matching: find.byType(TikumButton, skipOffstage: false))
    .evaluate()
    .first;

/// Finds [text] inside the button [element].
Finder _inside(Element element, Finder text) => find.descendant(
  of: find.byElementPredicate((e) => identical(e, element)),
  matching: text,
);

Future<void> _pumpApp(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    routes: [GoRoute(path: '/', builder: (_, _) => screen)],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiProvider.overrideWithValue(fileBackedApi())],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

/// POST /friends answers at once; nothing else is called.
class _InstantSocialActions extends SocialActions {
  _InstantSocialActions(super.ref);

  @override
  Future<Friendship> sendFriendRequest(String userId) async => Friendship(
    id: 'f-$userId',
    status: 'pending',
    direction: 'outgoing',
    user: _raka.user,
    createdAt: DateTime(2026, 12, 10),
  );
}

const _raka = UserListEntry(
  user: ProfileSummary(id: 'u-raka', name: 'Raka Pratama', username: 'raka'),
);

void main() {
  group('Join', () {
    testWidgets('the Join button shows its check, then becomes Chat in place, '
        'with one light haptic', (tester) async {
      final haptics = _recordHaptics(tester);
      await _pumpApp(tester, const SessionDetailScreen(sessionId: 's26'));
      final join = _buttonWith(find.textContaining('Join for '));

      await tester.tap(find.textContaining('Join for '));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Join session'));

      // The join works: the same button shows its check, before the bar
      // offers Leave.
      final leave = find.text('Leave');
      var checked = false;
      for (var i = 0; i < 60 && leave.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if ((join.widget as TikumButton).done) checked = true;
      }
      expect(checked, isTrue);
      expect(haptics, ['HapticFeedbackType.lightImpact']);

      // Mid-morph: Join leaves and Chat arrives inside the same button.
      expect(leave, findsOneWidget);
      expect(
        _inside(join, find.textContaining('Join for ', skipOffstage: false)),
        findsOneWidget,
      );
      expect(_inside(join, find.text('Chat')), findsOneWidget);

      await tester.pumpAndSettle();
      expect(_buttonWith(find.text('Chat')), same(join));
      expect((join.widget as TikumButton).done, isFalse);
      expect(
        find.textContaining('Join for ', skipOffstage: false),
        findsNothing,
      );
      expect(find.text('Leave'), findsOneWidget);
      expect(find.textContaining('You joined'), findsOneWidget);
      expect(haptics, ['HapticFeedbackType.lightImpact']);
    });
  });

  group('Add friend', () {
    testWidgets('a person row: Add becomes Requested in the same button', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1236, 2751);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const AddFriendsScreen()),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            friendSuggestionsProvider.overrideWith((ref) async => [_raka]),
            userSearchProvider.overrideWith((ref, text) => const []),
            outgoingFriendRequestsProvider.overrideWithBuild(
              (ref, _) async => const <Friendship>[],
            ),
            friendRequestsProvider.overrideWithBuild(
              (ref, _) async => const <Friendship>[],
            ),
            socialActionsProvider.overrideWith(_InstantSocialActions.new),
          ],
          child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      final add = _buttonWith(find.text('Add'));

      await tester.tap(find.text('Add'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // Both labels, one button: no second button swapped in.
      expect(_inside(add, find.text('Add')), findsOneWidget);
      expect(_inside(add, find.text('Requested')), findsOneWidget);
      expect(find.byType(TikumButton), findsOneWidget);

      await tester.pumpAndSettle();
      expect(_buttonWith(find.text('Requested')), same(add));
      expect(find.text('Add'), findsNothing);
      // Lets the toast hide so no timer outlives the test.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('a profile: Add friend becomes Requested in the same button, '
        'which slides left of Message', (tester) async {
      await _pumpApp(tester, const OtherProfileScreen(userId: 'u-dita'));
      final add = _buttonWith(find.text('Add friend'));
      final message = _buttonWith(find.text('Message'));
      double x(Element e) => tester
          .getCenter(find.byElementPredicate((el) => identical(el, e)))
          .dx;
      expect(x(add), greaterThan(x(message)));

      await tester.tap(find.text('Add friend'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(_inside(add, find.text('Requested')), findsOneWidget);

      await tester.pumpAndSettle();
      expect(_buttonWith(find.text('Requested')), same(add));
      expect(_buttonWith(find.text('Message')), same(message));
      expect(find.text('Add friend'), findsNothing);
      // Requested can cancel, so it sits left; Message is now the primary.
      expect(x(add), lessThan(x(message)));
      expect(
        (message.widget as TikumButton).variant,
        TikumButtonVariant.primary,
      );
      expect(
        (add.widget as TikumButton).variant,
        TikumButtonVariant.secondaryDestructive,
      );
    });
  });
}
