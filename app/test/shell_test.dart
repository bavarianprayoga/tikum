import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart'
    show MethodCall, StandardMethodCodec, SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/core/widgets/image.dart';
import 'package:tikum/core/widgets/host_widgets.dart';
import 'package:tikum/features/chats/media_viewer_screen.dart';
import 'package:tikum/features/discover/browse_session_card.dart';
import 'package:tikum/features/home/home_screen.dart';
import 'package:tikum/features/notifications/notifications_screen.dart';
import 'package:tikum/features/sessions/session_detail_screen.dart';
import 'package:tikum/features/users/other_profile_screen.dart';
import 'package:tikum/features/users/profile_screen.dart';
import 'package:tikum/features/users/settings_screen.dart';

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

GoRouter _router(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Scaffold).first));

/// The app's own widgets hear of [state] only through the platform.
Future<void> _sendLifecycle(WidgetTester tester, AppLifecycleState state) =>
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.lifecycle.name,
      SystemChannels.lifecycle.codec.encodeMessage('$state'),
      (_) {},
    );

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

  // A phone on its side: the cutout and a 3-button navigation bar covered
  // the ends of the bars, cards and buttons.
  testWidgets('in landscape pages keep clear of the cutout and the side bar', (
    tester,
  ) async {
    await pumpTikumApp(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(917, 412);
    tester.view.padding = const FakeViewPadding(left: 40, right: 48);
    tester.view.viewPadding = tester.view.padding;
    await tester.pumpAndSettle();
    for (final part in [
      find.byType(TikumTopBar),
      find.byKey(const PageStorageKey('home-feed')),
      find.byType(TikumTabBar),
    ]) {
      expect(tester.getRect(part).left, 40);
      expect(tester.getRect(part).right, 917 - 48);
    }
  });

  // Each kind of page brings its own insets.
  testWidgets('in landscape pushed pages keep clear, scrims reach the edges', (
    tester,
  ) async {
    await pumpTikumApp(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(917, 412);
    tester.view.padding = const FakeViewPadding(left: 40, right: 48);
    tester.view.viewPadding = tester.view.padding;
    final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
    for (final (page, part) in [
      ('/notifications', find.byType(TikumPageHeader)),
      ('/session/s19/edit', find.byType(TikumPageHeader)),
      ('/create/location/search', find.byType(TikumMapSearchBar)),
    ]) {
      unawaited(router.push(page));
      await tester.pumpAndSettle();
      final scaffold = find
          .ancestor(of: part, matching: find.byType(Scaffold))
          .first;
      expect(tester.getRect(scaffold).left, 40, reason: page);
      expect(tester.getRect(scaffold).right, 917 - 48, reason: page);
      router.pop();
      await tester.pumpAndSettle();
    }

    // The push banner is over the pages, so it has its own.
    showTikumBanner(
      tester.state<NavigatorState>(find.byType(Navigator).first).overlay!,
      title: 'A banner',
    );
    await tester.pump(const Duration(seconds: 1));
    final banner = tester.getRect(find.byKey(const ValueKey('tikum-banner')));
    expect(banner.left, greaterThan(40));
    expect(banner.right, lessThan(917 - 48));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Light strips stood beside the black photo viewer.
    unawaited(router.push('/chat/c-s1/media/m-1/0'));
    await tester.pumpAndSettle();
    final viewer = tester.getRect(find.byType(MediaViewerScreen));
    expect((viewer.left, viewer.right), (0, 917));
    router.pop();
    await tester.pumpAndSettle();

    // The strips beside a sheet stayed bright, and a tap there did nothing.
    unawaited(
      showTikumSheet<void>(
        tester.element(find.byType(TikumTabBar)),
        builder: (_) => const TikumSheet(title: 'A sheet', children: []),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(TikumSheet)).left, 40);
    expect(tester.getRect(find.byType(TikumSheet)).right, 917 - 48);
    await tester.tapAt(const Offset(10, 400));
    await tester.pumpAndSettle();
    expect(find.text('A sheet'), findsNothing);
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
    expect((image.image as TikumNetworkImage).url, photo);
  });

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

  // excludeSemantics drops the InkWell's own action: Switch Access and Voice
  // Access found nothing to activate on these.
  testWidgets('assistive tools can activate the tabs, bell, avatar and Back', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpTikumApp(tester);
    Future<void> activate(String label) async {
      tester.semantics.tap(find.semantics.byLabel(label));
      await tester.pumpAndSettle();
    }

    await activate('Notifications');
    expect(find.byType(NotificationsScreen), findsOneWidget);
    await activate('Back');
    expect(find.byType(NotificationsScreen), findsNothing);
    await activate('Profile');
    expect(find.byType(ProfileScreen), findsOneWidget);
    await activate('Settings');
    expect(find.byType(SettingsScreen), findsOneWidget);
    await activate('Back');
    await activate('Back');
    for (final (index, label) in [
      (1, 'Discover'),
      (3, 'Social'),
      (4, 'Sessions'),
      (0, 'Home'),
    ]) {
      await activate(label);
      expect(
        tester.widget<TikumTabBar>(find.byType(TikumTabBar)).currentIndex,
        index,
      );
    }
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

  // Android's back preview: the page follows the finger.
  testWidgets('a held back previews the page under a session', (tester) async {
    await pumpTikumApp(tester);
    _router(tester).push('/session/s19');
    await tester.pumpAndSettle();
    final session = find.byType(SessionDetailScreen);
    final route = ModalRoute.of(tester.element(session))!;

    await _holdBack(tester);
    expect(route.popGestureInProgress, isTrue);

    await _releaseBack(tester);
    expect(session, findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('a back gesture on a session from a link goes Home', (
    tester,
  ) async {
    await pumpTikumApp(tester);
    _router(tester).go('/s/s19');
    await tester.pumpAndSettle();
    expect(find.byType(SessionDetailScreen), findsOneWidget);

    await _holdBack(tester);
    await _releaseBack(tester);

    expect(find.byType(SessionDetailScreen), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets("a back arrow on a profile from a link goes Home", (
    tester,
  ) async {
    await pumpTikumApp(tester);
    _router(tester).go('/u/u-raka');
    await tester.pumpAndSettle();
    expect(find.byType(OtherProfileScreen), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();

    expect(find.byType(OtherProfileScreen), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  // The hidden tab's field took the focus again when the page closed.
  testWidgets("another tab's search field doesn't bring up the keyboard", (
    tester,
  ) async {
    await pumpTikumApp(tester);
    await tester.tap(_inTabBar('Social'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(EditableText));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    // Back closes the keyboard; the field keeps the focus.
    tester.testTextInput.hide();

    await tester.tap(_inTabBar('Home'));
    await tester.pumpAndSettle();
    _router(tester).push('/session/s19');
    await tester.pumpAndSettle();
    expect(find.byType(SessionDetailScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(HomeScreen), findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('Back on search results returns to the categories', (
    tester,
  ) async {
    // What Android was told last: false closes the app without asking it.
    bool? handlesBack;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
        handlesBack = call.arguments as bool;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await pumpTikumApp(tester);
    await _sendLifecycle(tester, AppLifecycleState.resumed);
    await tester.tap(_inTabBar('Discover'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'padel');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(handlesBack, isTrue);

    // Also after a session opened from the results has closed.
    await tester.tap(find.byType(BrowseSessionCard).first);
    await tester.pumpAndSettle();
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('Padel Fun Match'), findsOneWidget);
    expect(handlesBack, isTrue);

    // On another tab Back is that tab's own.
    await tester.tap(_inTabBar('Home'));
    await tester.pumpAndSettle();
    expect(await tester.binding.handlePopRoute(), isFalse);
    await tester.tap(_inTabBar('Discover'));
    await tester.pumpAndSettle();
    expect(find.text('Padel Fun Match'), findsOneWidget);
    expect(handlesBack, isTrue);

    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('Browse categories'), findsOneWidget);
    expect(find.text('Padel Fun Match'), findsNothing);
    expect(await tester.binding.handlePopRoute(), isFalse);
  });

  // go_router's own page has a button to '/', which no route answers.
  testWidgets('a link to nothing leads back to Home', (tester) async {
    await pumpTikumApp(tester);
    _router(tester).go('/s/s19/nothing');
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsNothing);

    await tester.tap(find.text('Go to Home'));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('bell opens Notifications and Back returns to Home', (
    tester,
  ) async {
    await pumpTikumApp(tester);

    await tester.tap(find.bySemanticsLabel('Notifications'));
    await tester.pumpAndSettle();
    expect(find.byType(NotificationsScreen), findsOneWidget);
    expect(find.text('Waiting for you'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(NotificationsScreen), findsNothing);
    expect(_inTopBar(_greeting), findsOneWidget);
  });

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
}
