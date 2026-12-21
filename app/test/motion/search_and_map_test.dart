import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/models/models.dart' show GeoPoint, PinLookup;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/host_widgets.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/features/chats/chat_screen.dart';
import 'package:tikum/features/chats/chat_tools_screens.dart';
import 'package:tikum/features/sessions/location_screens.dart';

import '../test_app.dart';

const GeoPoint _spot = (lat: -6.25, lng: 106.80);

void main() {
  group('the map clears while a finger moves it', () {
    late LocationMapCallbacks map;

    Future<void> pump(
      WidgetTester tester,
      Widget Function(Widget Function(LocationMapCallbacks)) screen, {
      bool reduced = false,
    }) async {
      tester.view.physicalSize = const Size(412, 917);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            apiProvider.overrideWithValue(fileBackedApi()),
            fixedLocation(),
            pinLookupProvider.overrideWith(
              (ref, point) async => const PinLookup(address: 'Jl. Senopati'),
            ),
          ],
          child: MaterialApp(
            theme: tikumTheme(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
              child: child!,
            ),
            home: screen((m) {
              map = m;
              return const ColoredBox(color: Color(0xFF000000));
            }),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // The first stop is the start position.
      map.onIdle();
      await tester.pumpAndSettle();
    }

    for (final (name, screen, button) in [
      (
        'location picker',
        (Widget Function(LocationMapCallbacks) m) =>
            LocationMapScreen(mapBuilder: m),
        'Use this location',
      ),
      (
        'home area',
        (Widget Function(LocationMapCallbacks) m) =>
            HomeAreaMapScreen(mapBuilder: m),
        'Set as home area',
      ),
    ]) {
      testWidgets(name, (tester) async {
        await pump(tester, screen);
        Rect bar() => tester.getRect(find.byType(TikumMapSearchBar));
        Rect use() => tester.getRect(find.widgetWithText(TikumButton, button));
        final barAt = bar();
        final useAt = use();

        map.onMoveStarted();
        map.onMove(_spot);
        await tester.pumpAndSettle();
        expect(bar().bottom, lessThan(barAt.top + 1));
        expect(use().top, greaterThan(useAt.top + 100));
        expect(
          tester.widget<TikumMapPin>(find.byType(TikumMapPin)).lifted,
          isTrue,
        );

        map.onIdle();
        await tester.pumpAndSettle();
        expect(bar(), barAt);
        expect(use(), useAt);
      });
    }

    testWidgets('reduced motion leaves them in place', (tester) async {
      await pump(
        tester,
        (m) => LocationMapScreen(mapBuilder: m),
        reduced: true,
      );
      final at = tester.getRect(find.byType(TikumMapSearchBar));
      map.onMoveStarted();
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(TikumMapSearchBar)), at);
    });
  });

  testWidgets('place search opens with its bar where the map had it', (
    tester,
  ) async {
    await pumpTikumApp(tester);
    final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
    unawaited(router.push('/create/location'));
    await tester.pumpAndSettle();
    final at = tester.getRect(find.byType(TikumMapSearchBar));

    await tester.tap(find.bySemanticsLabel('Search for a place'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    // Both screens are there, and the bar doesn't move.
    expect(find.byType(LocationMapScreen), findsOneWidget);
    expect(tester.getRect(find.byType(TikumMapSearchBar).last), at);
    await tester.pumpAndSettle();
    expect(find.text('Use current location'), findsOneWidget);
    expect(tester.getRect(find.byType(TikumMapSearchBar)), at);

    await tester.tap(find.bySemanticsLabel('Back').last);
    await tester.pumpAndSettle();
    expect(find.byType(LocationSearchScreen), findsNothing);
    expect(find.byType(LocationMapScreen), findsOneWidget);
  });

  testWidgets('chat search opens over the chat, and a tap outside closes it', (
    tester,
  ) async {
    await pumpTikumApp(tester);
    final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
    unawaited(router.push('/chat/c-sunmori'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();

    // The chat stays on screen behind it, and the field is in its header.
    expect(find.byType(ChatScreen), findsOneWidget);
    final field = find.descendant(
      of: find.byType(ChatSearchScreen),
      matching: find.byType(TikumSearchField),
    );
    expect(tester.getRect(field).bottom, lessThan(62));

    await tester.tapAt(const Offset(200, 700));
    await tester.pumpAndSettle();
    expect(find.byType(ChatSearchScreen), findsNothing);
    expect(find.byType(ChatScreen), findsOneWidget);
  });
}
