import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'test_app.dart';
import 'text_fits.dart';

void main() {
  setUpAll(loadAppFonts);

  // The whole app, text set the way a user sets it: Settings > Text size >
  // Extra large, on a phone at its default font size (1.3x) or at about
  // 1.5x (2x).
  group('screens at the largest text, 360 px wide', () {
    const routes = [
      '/home',
      '/discover',
      '/discover/category/sports',
      '/inbox',
      '/sessions',
      '/notifications',
      '/profile',
      '/user/u-raka',
      '/friends',
      '/settings',
      '/session/s19',
      '/session/s4-full',
      '/session/s15-requested',
      '/session/s21',
      '/chat/c-sunmori',
      '/chat/c-sunmori/search',
    ];
    for (final phone in [1.0, 2.0 / 1.3]) {
      final scale = (1.3 * phone).toStringAsFixed(1);
      for (final route in routes) {
        testWidgets('$route at ${scale}x', (tester) async {
          SharedPreferencesAsyncPlatform.instance =
              InMemorySharedPreferencesAsync.empty();
          final prefs = (await tester.runAsync(() async {
            final p = await devicePrefs();
            await p.setString('text_size', 'extra_large');
            return p;
          }))!;
          await pumpTikumApp(tester, prefs: prefs);
          smallPhone(tester);
          tester.platformDispatcher.textScaleFactorTestValue = phone;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await tester.pumpAndSettle();
          GoRouter.of(tester.element(find.byType(Scaffold).first)).push(route);
          await tester.pumpAndSettle();
          expectFits(tester);
          // Further down the page too: not a carousel, which can be below it.
          final list = find.byWidgetPredicate(
            (w) =>
                w is Scrollable &&
                axisDirectionToAxis(w.axisDirection) == Axis.vertical,
          );
          if (list.evaluate().isNotEmpty) {
            await tester.drag(list.last, const Offset(0, -600));
            await tester.pumpAndSettle();
            expectFits(tester);
          }
        });
      }
    }
  });
}
