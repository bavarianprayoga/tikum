import 'dart:ui' show GestureSettings;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/features/chats/media_viewer_screen.dart';

import 'test_app.dart';

/// The viewer on an album of two photos.
Future<void> _pumpAlbum(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  // An Android phone's touch slop, 8 dp.
  tester.view.gestureSettings = const GestureSettings(physicalTouchSlop: 24);
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  await backend.handle(
    'POST',
    '/chats/c-s1/messages',
    body: {
      'id': 'm-album',
      'attachments': [
        for (final name in ['games', 'sports'])
          {
            'file_path': 'assets/images/categories/$name.jpg',
            'media_type': 'photo',
            'width': 720,
            'height': 1280,
          },
      ],
    },
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiProvider.overrideWithValue(TikumApi(backend: backend))],
      child: MaterialApp(
        theme: tikumTheme(),
        home: const MediaViewerScreen(chatId: 'c-s1', messageId: 'm-album'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

double? _page(WidgetTester tester) =>
    tester.widget<PageView>(find.byType(PageView)).controller!.page;

Matrix4 _zoom(WidgetTester tester) => tester
    .widget<InteractiveViewer>(find.byType(InteractiveViewer).first)
    .transformationController!
    .value;

double _scale(WidgetTester tester) => _zoom(tester).getMaxScaleOnAxis();

/// Two fingers around the middle, from [from] to [to] px off it.
Future<void> _pinch(WidgetTester tester, double from, double to) async {
  final middle = tester.getCenter(find.byType(PageView));
  final a = await tester.startGesture(middle - Offset(0, from));
  final b = await tester.startGesture(middle + Offset(0, from));
  for (var i = 1; i <= 10; i++) {
    final at = from + (to - from) * i / 10;
    await a.moveTo(middle - Offset(0, at));
    await b.moveTo(middle + Offset(0, at));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await a.up();
  await b.up();
  await tester.pumpAndSettle();
}

/// One finger to the left, reported every 4 px as a touch screen does: the
/// first to pass its slop gets the drag.
Future<void> _swipeLeft(WidgetTester tester) async {
  final finger = await tester.startGesture(
    tester.getCenter(find.byType(PageView)) + const Offset(120, 0),
  );
  for (var i = 1; i <= 60; i++) {
    await finger.moveBy(
      const Offset(-4, 0),
      timeStamp: Duration(milliseconds: 4 * i),
    );
    if (i % 4 == 0) await tester.pump(const Duration(milliseconds: 16));
  }
  await finger.up(timeStamp: const Duration(milliseconds: 244));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('sideways in a zoomed photo of an album moves the photo, not '
      'the page', (tester) async {
    await _pumpAlbum(tester);
    await _pinch(tester, 40, 120);
    expect(_scale(tester), greaterThan(1.5));

    final before = _zoom(tester).getTranslation().x;
    await _swipeLeft(tester);
    expect(_page(tester), 0);
    expect(_zoom(tester).getTranslation().x, lessThan(before));

    // Zoomed out again, the album swipes on.
    await _pinch(tester, 160, 20);
    expect(_scale(tester), 1);
    await _swipeLeft(tester);
    expect(_page(tester), 1);
  });
}
