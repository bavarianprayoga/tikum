import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/dev_components_screen.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/core/widgets/photo_sheet.dart';
import 'package:tikum/features/chats/chat_screen.dart';
import 'package:tikum/features/discover/area_sheet.dart' as discover;
import 'package:tikum/features/discover/filter_sheet.dart';
import 'package:tikum/features/sessions/host_pickers.dart';
import 'package:tikum/features/sessions/host_session_view.dart';
import 'package:tikum/features/sessions/location_screens.dart';
import 'package:tikum/features/users/report_sheet.dart';

import 'sheet_dismissal.dart';
import 'test_app.dart';

void main() {
  for (final sheet in [
    'report',
    'reschedule',
    'photo',
    'deadline',
    'pin area',
    'discover area',
    'media',
    'filters',
    ...FilterSection.values.map((s) => s.name),
  ]) {
    testWidgets('$sheet closes by drag and scrim', (tester) async {
      tester.view.physicalSize = const Size(412, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            apiProvider.overrideWithValue(fileBackedApi()),
            fixedLocation(),
          ],
          child: MaterialApp(
            theme: tikumTheme(),
            home: Consumer(
              builder: (context, ref, _) {
                final s = ref.watch(sessionProvider('s19')).value;
                return Scaffold(
                  body: TextButton(
                    onPressed: s == null
                        ? null
                        : () {
                            switch (sheet) {
                              case 'report':
                                showReportSheet(
                                  context,
                                  ref,
                                  target: ReportTarget.session(
                                    sessionId: s.id,
                                    name: s.name,
                                  ),
                                );
                              case 'reschedule':
                                showRescheduleSheet(context, s);
                              case 'photo':
                                showPhotoSheet(
                                  context,
                                  title: 'Change photo',
                                  canRemove: true,
                                );
                              case 'deadline':
                                pickDeadlineHours(context, 1);
                              case 'pin area':
                                showAreaSheet(context, s.area, s.location);
                              case 'discover area':
                                discover.showAreaSheet(
                                  context,
                                  districts: const [],
                                );
                              case 'media':
                                showTikumSheet<void>(
                                  context,
                                  builder: (_) =>
                                      const SampleMediaPickerSheet(),
                                );
                              default:
                                showFilterSheet(
                                  context,
                                  initial: const SessionQuery(),
                                  showCategory: true,
                                  only: sheet == 'filters'
                                      ? null
                                      : FilterSection.values.byName(sheet),
                                );
                            }
                          },
                    child: const Text('Open'),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await checkSheetDismissal(tester, () => tester.tap(find.text('Open')));
    });
  }

  for (final (route, label) in [
    ('/settings', 'Theme'),
    ('/settings', 'Email'),
    ('/profile/edit', 'Change photo'),
    ('/create/new', 'Cover photo'),
    ('/chat/c-sunmori', 'Sunmori Crew'),
    ('/chat/c-dm-tika', 'Attach photos, videos or a location'),
    ('/home', 'Create'),
  ]) {
    testWidgets('$label sheet closes by drag and scrim', (tester) async {
      await pumpTikumApp(tester);
      if (route != '/home') {
        GoRouter.of(tester.element(find.byType(TikumTabBar))).push(route);
        await tester.pumpAndSettle();
      }
      await checkSheetDismissal(tester, () async {
        final button = switch (label) {
          'Cover photo' || 'Attach photos, videos or a location' =>
            find.bySemanticsLabel(label).last,
          'Create' => find.descendant(
            of: find.byType(TikumTabBar),
            matching: find.text(label),
          ),
          _ => find.text(label),
        };
        if (label == 'Cover photo') await tester.ensureVisible(button);
        await tester.tap(button);
      });
    });
  }

  testWidgets('component gallery sheet closes by drag and scrim', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(theme: tikumTheme(), home: const DevComponentsScreen()),
    );
    final button = find.text('Sheet');
    await tester.scrollUntilVisible(
      button,
      450,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await checkSheetDismissal(tester, () => tester.tap(button));
  });

  for (final screen in [const LocationMapScreen(), const HomeAreaMapScreen()]) {
    testWidgets('${screen.runtimeType} dismisses over the interactive map', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            apiProvider.overrideWithValue(fileBackedApi()),
            fixedLocation(),
          ],
          child: MaterialApp(theme: tikumTheme(), home: screen),
        ),
      );
      await tester.pumpAndSettle();
      final handle = find.byType(TikumSheetHandle);
      await tester.drag(handle, const Offset(0, 160));
      await tester.pumpAndSettle();
      expect(handle, findsNothing);
      await tester.tapAt(const Offset(100, 160));
      await tester.pumpAndSettle();
      expect(handle, findsOneWidget);
      await tester.tapAt(const Offset(100, 160));
      await tester.pumpAndSettle();
      expect(handle, findsNothing);
    });
  }
}
