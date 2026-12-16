import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/bars.dart';

import '../test_app.dart';

/// The bars of one tab, as the shell builds them: the bell on Home only,
/// [unread] on the bell and the Home tab, [social] on the Social tab.
Future<void> _pump(
  WidgetTester tester, {
  int tab = 0,
  int unread = 0,
  int social = 0,
  bool reduced = false,
}) => tester.pumpWidget(
  MaterialApp(
    theme: tikumTheme(),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
        child: Scaffold(
          appBar: TikumTopBar(
            title: 'Home',
            unreadCount: unread,
            onNotifications: tab == 0 ? () {} : null,
          ),
          bottomNavigationBar: TikumTabBar(
            currentIndex: tab,
            homeCount: unread,
            socialCount: social,
            onTap: (_) {},
          ),
        ),
      ),
    ),
  ),
);

enum _Badge { bell, home, social }

Finder _area(_Badge badge) => switch (badge) {
  _Badge.bell => find.descendant(
    of: find.byType(TikumTopBar),
    matching: find.byType(InkWell),
  ),
  _Badge.home => find.widgetWithText(InkWell, 'Home'),
  _Badge.social => find.widgetWithText(InkWell, 'Social'),
};

/// The badges tilted away from upright in this frame.
Set<_Badge> _tilted(WidgetTester tester) => {
  for (final badge in _Badge.values)
    for (final rotation in tester.widgetList<RotationTransition>(
      find.descendant(
        of: _area(badge),
        matching: find.byType(RotationTransition),
      ),
    ))
      if (rotation.turns.value.abs() > 0.0001) badge,
};

/// Every badge that tilts until the bars are still again.
Future<Set<_Badge>> _shaken(WidgetTester tester) async {
  final shaken = <_Badge>{};
  for (var i = 0; i < 60; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    shaken.addAll(_tilted(tester));
  }
  expect(_tilted(tester), isEmpty, reason: 'it ends upright');
  return shaken;
}

/// Leaves the app for another one and opens it again.
void _reopen(WidgetTester tester) {
  for (final state in const [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void main() {
  testWidgets('the bell shakes when a notification arrives', (tester) async {
    await _pump(tester);
    expect(await _shaken(tester), isEmpty);

    await _pump(tester, unread: 1);
    expect(await _shaken(tester), {_Badge.bell});

    // One more while some are unread.
    await _pump(tester, unread: 2);
    expect(await _shaken(tester), {_Badge.bell});
  });

  testWidgets('reading and reloading the same count shake nothing', (
    tester,
  ) async {
    await _pump(tester, unread: 3, social: 3);
    await _shaken(tester);

    await _pump(tester, unread: 3, social: 3);
    expect(await _shaken(tester), isEmpty);
    await _pump(tester, unread: 1, social: 2);
    expect(await _shaken(tester), isEmpty);
    await _pump(tester);
    expect(await _shaken(tester), isEmpty);
  });

  testWidgets('on another tab the Home icon shakes for a notification', (
    tester,
  ) async {
    await _pump(tester, tab: 1, unread: 1);
    await _shaken(tester);
    await _pump(tester, tab: 1, unread: 2);
    expect(await _shaken(tester), {_Badge.home});
  });

  testWidgets('switching tabs shakes nothing', (tester) async {
    await _pump(tester, unread: 2, social: 2);
    await _shaken(tester);
    for (final tab in [1, 3, 0, 4, 0]) {
      await _pump(tester, tab: tab, unread: 2, social: 2);
      expect(await _shaken(tester), isEmpty, reason: 'tab $tab');
    }
  });

  testWidgets('Social shakes for a message, not while it is open', (
    tester,
  ) async {
    await _pump(tester);
    await _pump(tester, social: 1);
    expect(await _shaken(tester), {_Badge.social});

    await _pump(tester, tab: 3, social: 1);
    await _shaken(tester);
    await _pump(tester, tab: 3, social: 2);
    expect(await _shaken(tester), isEmpty);
  });

  testWidgets('opening the app again shakes what is unread', (tester) async {
    await _pump(tester, unread: 2);
    await _shaken(tester);
    _reopen(tester);
    expect(await _shaken(tester), {_Badge.bell});

    await _pump(tester, tab: 1, unread: 2, social: 1);
    await _shaken(tester);
    _reopen(tester);
    expect(await _shaken(tester), {_Badge.home, _Badge.social});

    await _pump(tester);
    await _shaken(tester);
    _reopen(tester);
    expect(await _shaken(tester), isEmpty);
  });

  // The notification shade and permission dialogs only make the app
  // inactive: it was never away.
  testWidgets('a system dialog over the app shakes nothing', (tester) async {
    await _pump(tester, unread: 2);
    await _shaken(tester);
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(await _shaken(tester), isEmpty);
  });

  // A chat or Notifications covers the bars: a shake there would wait and
  // play on the way back, maybe with everything read.
  testWidgets('nothing shakes late after a page that covered it', (
    tester,
  ) async {
    await _pump(tester, unread: 2, social: 1);
    await _shaken(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => const Text('A chat')),
    );
    await tester.pumpAndSettle();
    _reopen(tester);
    await tester.pump();
    await _pump(tester, unread: 3, social: 2);
    await tester.pump();
    await _pump(tester);
    await tester.pump();

    navigator.pop();
    expect(await _shaken(tester), isEmpty);
  });

  testWidgets('reduced motion: nothing shakes', (tester) async {
    await _pump(tester, reduced: true);
    await _pump(tester, unread: 1, social: 1, reduced: true);
    expect(await _shaken(tester), isEmpty);
    _reopen(tester);
    expect(await _shaken(tester), isEmpty);
  });

  testWidgets('starting the app with unread ones shakes them', (tester) async {
    final shaken = <_Badge>{};
    // pumpTikumApp settles, so watch the frames it draws.
    tester.binding.addPersistentFrameCallback((_) {
      tester.binding.addPostFrameCallback((_) {
        if (find.byType(TikumTabBar).evaluate().isNotEmpty) {
          shaken.addAll(_tilted(tester));
        }
      });
    });
    await pumpTikumApp(tester);
    expect(shaken, {_Badge.bell, _Badge.social});
  });
}
