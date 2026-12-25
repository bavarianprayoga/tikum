import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/media_uploader.dart';
import 'package:tikum/core/motion.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/features/users/edit_profile_screen.dart';

import '../test_app.dart';

/// A 1x1 PNG, so Image.memory has real bytes.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

/// Picks [_png]; each upload waits for [answer] and reports through the
/// captured [onProgress].
class _FakeUploader implements ProgressMediaUploader {
  Completer<String> answer = Completer<String>();
  UploadProgress? onProgress;

  @override
  Future<PickedImage?> pickImage({
    bool camera = false,
    double maxWidth = photoMaxWidth,
  }) async => PickedImage(_png, 'image/png');

  @override
  Future<String> uploadWithProgress(
    PickedMedia media, {
    required String purpose,
    Map<String, String> fields = const {},
    UploadProgress? onProgress,
  }) {
    this.onProgress = onProgress;
    return answer.future;
  }

  @override
  Future<String> upload(
    PickedMedia media, {
    required String purpose,
    Map<String, String> fields = const {},
  }) => uploadWithProgress(media, purpose: purpose, fields: fields);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Finder _memoryImage() =>
    find.byWidgetPredicate((w) => w is Image && w.image is MemoryImage);

Future<_FakeUploader> _pumpEditProfile(WidgetTester tester) async {
  tester.view.physicalSize = const Size(412, 917);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final uploader = _FakeUploader();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(fileBackedApi()),
        mediaUploaderProvider.overrideWithValue(uploader),
      ],
      child: MaterialApp(theme: tikumTheme(), home: const EditProfileScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return uploader;
}

Future<void> _pickDevicePhoto(WidgetTester tester) async {
  await tester.tap(find.text('Change photo'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Choose a photo'));
  await tester.pump();
  await tester.pump();
}

AnimatedOpacity _uploadLayer(WidgetTester tester) => tester
    .widget<AnimatedOpacity>(find.byKey(const ValueKey('photo-upload-layer')));

double? _ringValue(WidgetTester tester) => tester
    .widget<CircularProgressIndicator>(
      find.descendant(
        of: find.byKey(const ValueKey('photo-upload-layer')),
        matching: find.byType(CircularProgressIndicator),
      ),
    )
    .value;

void main() {
  group('Small value changes', () {
    testWidgets('photo shows immediately with progress, then clears', (
      tester,
    ) async {
      final uploader = await _pumpEditProfile(tester);
      expect(_memoryImage(), findsNothing);

      await _pickDevicePhoto(tester);
      await tester.pumpAndSettle();
      // The picked photo is on screen before the upload ends, dimmed, with
      // a determinate ring.
      expect(_memoryImage(), findsOneWidget);
      expect(_uploadLayer(tester).opacity, 1);
      expect(_ringValue(tester), 0);

      uploader.onProgress!(50, 100);
      await tester.pump();
      expect(_ringValue(tester), 0.5);

      uploader.answer.complete('avatars/me.png');
      await tester.pump();
      await tester.pump();
      expect(_uploadLayer(tester).opacity, 0);
      expect(_uploadLayer(tester).duration, TikumMotion.medium);
      await tester.pumpAndSettle();
      expect(_memoryImage(), findsOneWidget);
    });

    testWidgets('failed upload restores the old photo', (tester) async {
      final uploader = await _pumpEditProfile(tester);
      expect(_memoryImage(), findsNothing);

      await _pickDevicePhoto(tester);
      await tester.pumpAndSettle();
      expect(_memoryImage(), findsOneWidget);

      uploader.answer.completeError(
        const TikumApiException(0, "Couldn't upload the photo. Try again."),
      );
      await tester.pump();
      await tester.pump();
      expect(_memoryImage(), findsNothing);
      expect(_uploadLayer(tester).opacity, 0);
      await tester.pumpAndSettle();
      expect(
        find.text("Couldn't upload the photo. Try again."),
        findsOneWidget,
      );
    });
  });
}
