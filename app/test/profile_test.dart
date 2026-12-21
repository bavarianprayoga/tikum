import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/profile_widgets.dart';
import 'package:tikum/core/widgets/rows.dart' show TikumStat;
import 'package:tikum/features/notifications/notifications_screen.dart';
import 'package:tikum/features/sessions/session_detail_screen.dart';
import 'package:tikum/features/users/friends_screen.dart';
import 'package:tikum/features/users/other_profile_screen.dart';
import 'package:tikum/features/users/profile_screen.dart';
import 'package:tikum/features/users/report_sheet.dart'
    show blockDialogMessage, blockEffectMessage;
import 'package:tikum/features/users/push_settings_screen.dart';
import 'package:tikum/features/users/settings_screen.dart';
import 'package:tikum/features/users/user_friends_screen.dart';
import 'package:tikum/features/users/user_sessions_screen.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/main.dart' show TikumTextScale;

/// Fixtures are read synchronously from disk (flutter test runs in the
/// package root), so loading completes inside the fake-async test zone.
TikumApi _testApi() => TikumApi(
  backend: SampleBackend(
    loadAsset: (key) async => File(key).readAsStringSync(),
  ),
);

/// The milestone-5 screens behind a small router, with the app's text
/// scale applied as in main.dart.
Future<void> _pump(
  WidgetTester tester,
  String location, {
  TikumApi? api,
}) async {
  final router = GoRouter(
    initialLocation: location,
    routes: [
      GoRoute(
        path: '/notifications',
        builder: (context, state) => const NotificationsScreen(),
      ),
      GoRoute(
        path: '/profile',
        builder: (context, state) => const ProfileScreen(),
      ),
      GoRoute(
        path: '/user/:id',
        builder: (context, state) =>
            OtherProfileScreen(userId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/user/:id/friends',
        builder: (context, state) =>
            UserFriendsScreen(userId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/user/:id/sessions',
        builder: (context, state) => UserSessionsScreen(
          userId: state.pathParameters['id']!,
          tab: state.uri.queryParameters['tab'],
        ),
      ),
      GoRoute(
        path: '/friends',
        builder: (context, state) => const FriendsScreen(),
      ),
      GoRoute(
        path: '/settings',
        builder: (context, state) => const SettingsScreen(),
      ),
      GoRoute(
        path: '/settings/push',
        builder: (context, state) => const PushSettingsScreen(),
      ),
      GoRoute(
        path: '/session/:id',
        builder: (context, state) =>
            SessionDetailScreen(sessionId: state.pathParameters['id']!),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiProvider.overrideWithValue(api ?? _testApi())],
      child: MaterialApp.router(
        theme: tikumTheme(),
        routerConfig: router,
        builder: (context, child) =>
            TikumTextScale(child: child ?? const SizedBox.shrink()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Answers from the sample backend; once [holdGets] is set, GET
/// /me/notification-settings waits for it.
class _HeldSettings implements ApiTransport {
  _HeldSettings(this._backend);

  final SampleBackend _backend;
  Completer<void>? holdGets;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'GET') await holdGets?.future;
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// Answers from the sample backend, but refuses PATCH /me once [answer]
/// completes.
class _RefusedProfile implements ApiTransport {
  _RefusedProfile(this._backend);

  final SampleBackend _backend;
  final answer = Completer<void>();

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'PATCH' && path == '/me') {
      await answer.future;
      throw const TikumApiException(0, 'No connection');
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

TikumButton _button(WidgetTester tester, String label) =>
    tester.widget<TikumButton>(find.widgetWithText(TikumButton, label));

void main() {
  testWidgets('Notifications shows "Waiting for you" with Car Meetup', (
    tester,
  ) async {
    await _pump(tester, '/notifications');

    expect(find.text('Waiting for you'), findsOneWidget);
    expect(find.text('Car Meetup'), findsWidgets);
    expect(find.text('Cancel session'), findsOneWidget);
    expect(find.text('Reschedule'), findsOneWidget);
    expect(
      _button(tester, 'Cancel session').variant,
      TikumButtonVariant.secondaryDestructive,
    );
  });

  testWidgets('the Friends tab accepts Nadia', (tester) async {
    await _pump(tester, '/notifications');

    await tester.tap(find.text('Friends'));
    await tester.pumpAndSettle();
    expect(find.text('Nadia'), findsOneWidget);
    expect(find.text('Accept'), findsOneWidget);

    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();

    expect(find.text('Accept'), findsNothing);
    expect(find.text('You and Nadia are now friends'), findsOneWidget);
  });

  testWidgets('the friend count on Profile opens Friends, Back returns', (
    tester,
  ) async {
    await _pump(tester, '/profile');

    await tester.tap(find.textContaining('friend'));
    await tester.pumpAndSettle();
    expect(find.byType(FriendsScreen), findsOneWidget);
    expect(find.text('Search by name or username'), findsOneWidget);

    // The header's Back, then the system Back, both land on Profile.
    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(FriendsScreen), findsNothing);
    expect(find.byType(ProfileScreen), findsOneWidget);

    await tester.tap(find.textContaining('friend'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(FriendsScreen), findsNothing);
    expect(find.byType(ProfileScreen), findsOneWidget);
  });

  testWidgets("Raka's profile shows 18 of 18 and Report Raka", (tester) async {
    await _pump(tester, '/user/u-raka');

    expect(find.text('18 of 18'), findsOneWidget);
    expect(find.text('Report Raka'), findsOneWidget);
    expect(find.text('Message'), findsOneWidget);
    final friends = find.widgetWithText(TikumTextButton, 'Friends');
    expect(tester.widget<TikumTextButton>(friends).tone, TikumTone.alert);
    expect(
      tester.getCenter(friends).dx,
      lessThan(tester.getCenter(find.text('Message')).dx),
    );
    await tester.tap(friends);
    await tester.pumpAndSettle();
    expect(friends, findsNothing);
    expect(find.text('You unfriended Raka'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(friends, findsOneWidget);
  });

  // Block and Report's Also block say what a block does the same way, as
  // the chat and Message requests dialogs do (blockDialogMessage).
  testWidgets('Block and Also block describe a block the same way', (
    tester,
  ) async {
    await _pump(tester, '/user/u-raka');

    await tester.ensureVisible(find.text('Block Raka'));
    await tester.tap(find.text('Block Raka'));
    await tester.pumpAndSettle();
    expect(find.text(blockDialogMessage), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Report Raka'));
    await tester.tap(find.text('Report Raka'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Something else'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(blockEffectMessage));
    expect(find.text(blockEffectMessage), findsOneWidget);
  });

  // BB-TM-01: Dita's sample profile has one friend.
  testWidgets('a profile with one friend says "1 friend"', (tester) async {
    await _pump(tester, '/user/u-dita');

    expect(find.text('friend'), findsOneWidget);
    expect(find.text('friends'), findsNothing);
  });

  testWidgets(
    "Raka's friends list puts you first, then your friends, by name",
    (tester) async {
      await _pump(tester, '/user/u-raka');

      // A screen reader hears a button it can activate.
      expect(
        tester.getSemantics(find.bySemanticsLabel('21 friends')),
        isSemantics(isButton: true, hasTapAction: true),
      );
      await tester.tap(find.text('friends'));
      await tester.pumpAndSettle();
      expect(find.byType(UserFriendsScreen), findsOneWidget);
      expect(find.text("Raka's friends"), findsOneWidget);
      final names = ['Alvin Wijaya', 'Dimas', 'Tika', 'Andre Putra', 'Lina'];
      final tops = [for (final n in names) tester.getTopLeft(find.text(n)).dy];
      expect(tops, [...tops]..sort());
      expect(find.text('You'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'and');
      await tester.pumpAndSettle();
      expect(find.text('Andre Putra'), findsOneWidget);
      expect(find.text('Tika'), findsNothing);

      await tester.tap(find.text('Andre Putra'));
      await tester.pumpAndSettle();
      expect(find.text('Report Andre'), findsOneWidget);
    },
  );

  testWidgets("Raka's profile names our mutual friends and opens his list", (
    tester,
  ) async {
    await _pump(tester, '/user/u-raka');

    expect(find.text('@raka'), findsOneWidget);
    await tester.tap(find.text('Friends with Dimas and Tika'));
    await tester.pumpAndSettle();
    expect(find.byType(UserFriendsScreen), findsOneWidget);
  });

  testWidgets("Yoga's hosted count opens his sessions on the Hosted tab", (
    tester,
  ) async {
    await _pump(tester, '/user/u-yoga');

    await tester.tap(find.text('hosted'));
    await tester.pumpAndSettle();
    expect(find.byType(UserSessionsScreen), findsOneWidget);
    expect(find.text("Yoga's sessions"), findsOneWidget);
    // Newest first.
    expect(
      tester.getTopLeft(find.text('Morning Cycling')).dy,
      lessThan(tester.getTopLeft(find.text('Chess Meetup')).dy),
    );

    await tester.tap(find.text('20 attended'));
    await tester.pumpAndSettle();
    expect(find.text('Morning Cycling'), findsNothing);
    expect(find.text("Yoga hasn't attended any sessions yet"), findsOneWidget);
  });

  testWidgets('my attended count opens my sessions on the Attended tab', (
    tester,
  ) async {
    await _pump(tester, '/profile');

    await tester.tap(find.text('attended'));
    await tester.pumpAndSettle();
    expect(find.text('Your sessions'), findsOneWidget);
    expect(find.text('24 attended'), findsOneWidget);
    expect(find.text('Morning Cycling'), findsOneWidget);
  });

  testWidgets(
    "Dita's hidden friends list says so on tap, and 0 hosted still opens",
    (tester) async {
      await _pump(tester, '/user/u-dita');

      // A lock and no chevron: the tap explains, it opens nothing.
      final stat = find.ancestor(
        of: find.text('friend'),
        matching: find.byType(TikumStat),
      );
      final icons = tester.widgetList<TikumIcon>(
        find.descendant(of: stat, matching: find.byType(TikumIcon)),
      );
      expect(icons.map((i) => i.icon), [TikumIcons.lock]);

      await tester.tap(find.text('friend'));
      await tester.pumpAndSettle();
      expect(find.text("Dita's friends list is private"), findsOneWidget);
      expect(find.byType(UserFriendsScreen), findsNothing);

      await tester.tap(find.text('hosted'));
      await tester.pumpAndSettle();
      expect(find.byType(UserSessionsScreen), findsOneWidget);
      expect(find.text("Dita hasn't hosted any sessions yet"), findsOneWidget);
    },
  );

  testWidgets('no stat of someone I blocked takes a tap', (tester) async {
    await _pump(tester, '/user/u-dian');

    final stats = tester.widgetList<TikumStat>(find.byType(TikumStat));
    expect(stats, hasLength(3));
    expect(stats.every((s) => s.onTap == null && !s.locked), isTrue);
  });

  testWidgets('Who can see my friends saves Only me', (tester) async {
    await _pump(tester, '/settings');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SettingsScreen)),
    );

    await tester.ensureVisible(find.text('Who can see my friends'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Who can see my friends'));
    await tester.pumpAndSettle();
    expect(
      find.text('Everyone still sees your friend count and mutual friends'),
      findsOneWidget,
    );
    await tester.tap(find.text('Only me'));
    await tester.pumpAndSettle();

    expect(container.read(meProvider).value!.friendsVisibility, 'nobody');
    expect(find.text('Only me'), findsOneWidget);
  });

  testWidgets('a picked setting shows at once and rolls back when refused', (
    tester,
  ) async {
    final backend = SampleBackend(
      loadAsset: (key) async => File(key).readAsStringSync(),
    );
    final transport = _RefusedProfile(backend);
    await _pump(
      tester,
      '/settings',
      api: TikumApi(backend: backend, live: transport),
    );
    String? shown() => tester
        .widget<TikumSettingsRow>(
          find.widgetWithText(TikumSettingsRow, 'Who can see my friends'),
        )
        .value;
    final before = shown();
    expect(before, isNot('Only me'));

    await tester.ensureVisible(find.text('Who can see my friends'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Who can see my friends'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Only me'));
    await tester.pumpAndSettle();
    expect(shown(), 'Only me');

    transport.answer.complete();
    await tester.pumpAndSettle();
    expect(shown(), before);
    expect(find.text('No connection'), findsOneWidget);
  });

  testWidgets('the report sheet enables Submit only after a reason', (
    tester,
  ) async {
    await _pump(tester, '/user/u-raka');

    await tester.ensureVisible(find.text('Report Raka'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Report Raka'));
    await tester.pumpAndSettle();

    expect(find.text("Raka won't know it was you"), findsOneWidget);
    expect(_button(tester, 'Send report').onPressed, isNull);

    await tester.tap(find.text("Didn't show up or cancelled last minute"));
    await tester.pumpAndSettle();

    expect(_button(tester, 'Send report').onPressed, isNotNull);
  });

  testWidgets('Text size Large changes the text scale', (tester) async {
    await _pump(tester, '/settings');

    final settings = find.byType(SettingsScreen);
    final container = ProviderScope.containerOf(tester.element(settings));
    expect(container.read(textScaleProvider), 1.0);

    await tester.ensureVisible(find.text('Text size'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Text size'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Large'));
    await tester.pumpAndSettle();

    expect(container.read(textScaleProvider), 1.15);
    expect(
      MediaQuery.textScalerOf(tester.element(settings)).scale(10),
      closeTo(11.5, 0.001),
    );
  });

  // Audit B7: the pending value was dropped when the PUT answered, while
  // the list was still being reloaded with the old value.
  testWidgets('a push toggle keeps its new value while the list reloads', (
    tester,
  ) async {
    final backend = SampleBackend(
      loadAsset: (key) async => File(key).readAsStringSync(),
    );
    final transport = _HeldSettings(backend);
    await _pump(
      tester,
      '/settings',
      api: TikumApi(backend: backend, live: transport),
    );
    String? summary() => tester
        .widget<TikumSettingsRow>(
          find.widgetWithText(
            TikumSettingsRow,
            'Push notifications',
            skipOffstage: false,
          ),
        )
        .value;
    final summaryBefore = summary();
    await tester.tap(find.text('Push notifications'));
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('setting-session_updates'));
    bool shown() => tester.widget<TikumSettingsRow>(row).toggleValue;
    final before = shown();

    final hold = transport.holdGets = Completer<void>();
    await tester.tap(row);
    await tester.pump();
    await tester.pump();
    expect(shown(), !before);

    hold.complete();
    await tester.pumpAndSettle();
    expect(shown(), !before);
    // Back on Settings, the row says how many are on.
    await tester.tap(find.bySemanticsLabel('Back').last);
    await tester.pumpAndSettle();
    expect(summary(), isNot(summaryBefore));
  });
}
