import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/profile_widgets.dart';
import 'package:tikum/core/widgets/rows.dart';
import 'package:tikum/core/widgets/skeleton.dart';
import 'package:tikum/core/widgets/ticket.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/main.dart';

import 'test_app.dart';

/// Answers from the sample backend; GET [held] waits for [release].
class _Gate implements ApiTransport {
  _Gate(this._backend, this.held);

  final SampleBackend _backend;
  final String held;
  final _open = Completer<void>();

  void release() {
    if (!_open.isCompleted) _open.complete();
  }

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (path == held) await _open.future;
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// The app's own fonts: the test font is far wider and wraps titles that fit
/// on a phone.
Future<void> _loadFonts() async {
  const fonts = {
    'Plus Jakarta Sans': 'PlusJakartaSans',
    'Barlow Condensed': 'BarlowCondensed',
    'Roboto Mono': 'RobotoMono',
  };
  final files = Directory('assets/fonts').listSync().whereType<File>();
  for (final MapEntry(key: family, value: name) in fonts.entries) {
    final loader = FontLoader(family);
    for (final file in files.where((f) => f.path.contains('$name-'))) {
      loader.addFont(file.readAsBytes().then((b) => b.buffer.asByteData()));
    }
    await loader.load();
  }
}

/// The shimmer never settles, so a loading page is pumped for a while.
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Opens the app 412 px wide and [height] tall with GET [held] unanswered,
/// then taps each of [taps].
Future<_Gate> _pumpLoading(
  WidgetTester tester, {
  required String held,
  List<String> taps = const [],
  double height = 917,
}) async {
  tester.view.physicalSize = Size(1236, height * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  final gate = _Gate(backend, held);
  addTearDown(gate.release);
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(TikumApi(backend: backend, live: gate)),
        authProvider.overrideWith(
          () => AuthNotifier(const AuthState(signedIn: true)),
        ),
        fixedLocation(),
      ],
      child: const TikumApp(),
    ),
  );
  await _frames(tester);
  for (final label in taps) {
    await tester.tap(find.text(label).first);
    await _frames(tester);
  }
  return gate;
}

Future<void> _pumpPair(
  WidgetTester tester,
  Widget real,
  Widget skeleton, {
  required double textScale,
  double width = 380,
}) => tester.pumpWidget(
  MaterialApp(
    theme: tikumTheme(Brightness.dark),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [real, skeleton],
              ),
            ),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  setUpAll(_loadFonts);

  group('a skeleton is as large as what it stands in for', () {
    for (final scale in [1.0, 1.3, 2.0]) {
      for (final width in [null, 234.0]) {
        testWidgets('session card, width $width, text $scale', (tester) async {
          await _pumpPair(
            tester,
            TikumSessionCard(
              categoryName: 'Sports',
              categoryColor: TikumColors.category('sports'),
              whenLabel: '15 Nov',
              title: 'Padel',
              imagePath: 'assets/images/none.png',
              venue: 'Padel Point',
              area: 'Bintaro',
              distance: '2.4 km',
              feeLabel: 'Free',
              filled: 2,
              max: 4,
              hostLabel: 'Hosted by Andre',
              width: width,
            ),
            TikumCardSkeleton(width: width),
            textScale: scale,
          );
          expect(
            tester.getSize(find.byType(TikumCardSkeleton)),
            tester.getSize(find.byType(TikumSessionCard)),
          );
        });
      }

      for (final (kind, type, row) in <(TikumRowKind, Type, Widget)>[
        (
          TikumRowKind.person,
          TikumUserRow,
          const TikumUserRow(initials: 'RP', name: 'Raka', subtitle: '@raka'),
        ),
        (
          TikumRowKind.chat,
          TikumChatRow,
          const TikumChatRow(
            type: TikumChatRowType.dm,
            title: 'Raka',
            time: '2m',
            preview: 'See you',
            initials: 'RP',
          ),
        ),
        (
          TikumRowKind.notification,
          TikumNotificationCard,
          TikumNotificationCard.session(
            day: '15',
            month: 'Nov',
            categoryColor: TikumColors.category('sports'),
            title: 'Padel',
            time: '2m',
            message: 'Yoga\napproved your request',
          ),
        ),
      ]) {
        testWidgets('${kind.name} row, text $scale', (tester) async {
          await _pumpPair(
            tester,
            row,
            TikumRowsSkeleton(kind, count: 1),
            textScale: scale,
          );
          expect(
            tester.getSize(find.byType(TikumRowsSkeleton)).height -
                TikumRowsSkeleton.gapOf(kind),
            tester.getSize(find.byType(type)).height,
          );
        });
      }

      testWidgets('session row, text $scale', (tester) async {
        await _pumpPair(
          tester,
          TikumSessionListRow(
            status: TikumListStatus.upcoming,
            timeLabel: '19:00',
            untilLabel: 'to 21:00',
            title: 'Padel',
            category: 'Sports',
            locationLine: 'Padel Point, Bintaro',
            filled: 2,
            max: 4,
            feeLabel: 'Free',
            imagePath: 'assets/images/none.png',
            categoryColor: TikumColors.category('sports'),
          ),
          const TikumRowSkeleton(),
          textScale: scale,
        );
        expect(
          tester.getSize(find.byType(TikumRowSkeleton)),
          tester.getSize(find.byType(TikumSessionListRow)),
        );
      });

      testWidgets('category tile, text $scale', (tester) async {
        await _pumpPair(
          tester,
          TikumCategoryTile(
            label: 'Sports',
            activities: 'Running',
            imagePath: 'assets/images/none.png',
            categoryColor: TikumColors.category('sports'),
          ),
          const TikumTileSkeleton(),
          textScale: scale,
        );
        expect(
          tester.getSize(find.byType(TikumTileSkeleton)),
          tester.getSize(find.byType(TikumCategoryTile)),
        );
      });
    }
  });

  group('a page loads without moving', () {
    testWidgets('Category', (tester) async {
      final gate = await _pumpLoading(
        tester,
        held: '/sessions',
        taps: ['Discover', 'Sports'],
      );
      final loading = tester.getRect(find.byType(TikumCardSkeleton).first);
      gate.release();
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(TikumSessionCard).first), loading);
    });

    testWidgets('Discover', (tester) async {
      final gate = await _pumpLoading(
        tester,
        held: '/categories',
        taps: ['Discover'],
      );
      final loading = tester.getRect(find.byType(TikumTileSkeleton).first);
      gate.release();
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(TikumCategoryTile).first), loading);
    });

    testWidgets('Sessions', (tester) async {
      final gate = await _pumpLoading(
        tester,
        held: '/me/sessions',
        taps: ['Sessions'],
      );
      final loading = tester.getRect(find.byType(TikumRowSkeleton).first);
      gate.release();
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(TikumSessionListRow).first), loading);
    });

    for (final scale in [1.0, 1.3]) {
      testWidgets('Home, text $scale', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        // Tall enough to show the first carousel without scrolling.
        final gate = await _pumpLoading(tester, held: '/home', height: 1500);
        final row = tester.getRect(find.byType(TikumRowSkeleton).first);
        final stub = tester.getRect(find.byType(TikumStubSkeleton).first);
        final card = tester.getRect(find.byType(TikumCardSkeleton).first);
        gate.release();
        await tester.pumpAndSettle();
        // The sample user has a session on: Happening now sits above the
        // rest and moves it all down by the same distance.
        final rows = find.byType(TikumSessionListRow);
        final down = tester.getTopLeft(rows.first).dy - row.top;
        expect(tester.getRect(rows.first), row.translate(0, down));
        expect(
          tester.getRect(find.byKey(const ValueKey('category-stub-sports'))),
          stub.translate(0, down),
        );
        expect(
          tester.getRect(
            find.widgetWithText(TikumSessionCard, 'Basketball 3x3'),
          ),
          card.translate(0, down),
        );
      });
    }
  });
}
