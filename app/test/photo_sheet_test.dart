import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/media_uploader.dart';
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/main.dart';

import 'test_app.dart';

/// The camera and the photo picker give [photo] (null: closed without one),
/// or throw [cameraError].
class _FakeUploader implements MediaUploader {
  _FakeUploader({this.photo, this.cameraError});

  final PickedImage? photo;
  final Exception? cameraError;
  final picks = <({bool camera, double maxWidth})>[];
  final uploads = <PickedMedia>[];

  @override
  Future<PickedImage?> pickImage({
    bool camera = false,
    double maxWidth = photoMaxWidth,
  }) async {
    picks.add((camera: camera, maxWidth: maxWidth));
    if (cameraError case final error?) throw error;
    return photo;
  }

  @override
  Future<String> upload(
    PickedMedia media, {
    required String purpose,
    Map<String, String> fields = const {},
  }) async {
    uploads.add(media);
    return 'u-alvin/new.jpg';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PickedImage _photo() => PickedImage(
  File('assets/images/sessions/board-game-night.jpg').readAsBytesSync(),
  'image/jpeg',
);

Finder _memoryImage() =>
    find.byWidgetPredicate((w) => w is Image && w.image is MemoryImage);

/// Opens [route] in the signed-in app, with device photos from [uploader].
Future<void> _open(
  WidgetTester tester,
  _FakeUploader uploader,
  String route,
) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(fileBackedApi()),
        mediaUploaderProvider.overrideWithValue(uploader),
        authProvider.overrideWith(
          () => AuthNotifier(const Ready(sampleUserId)),
        ),
        fixedLocation(),
      ],
      child: const TikumApp(),
    ),
  );
  await tester.pumpAndSettle();
  GoRouter.of(tester.element(find.byType(Scaffold).first)).push(route);
  await tester.pumpAndSettle();
}

Future<void> _takePhoto(
  WidgetTester tester,
  String button, {
  String from = 'Take photo',
}) async {
  await tester.tap(find.text(button));
  await tester.pumpAndSettle();
  await tester.tap(find.text(from));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Create session: a photo from the camera becomes the cover', (
    tester,
  ) async {
    final uploader = _FakeUploader(photo: _photo());
    await _open(tester, uploader, '/create/new');

    await _takePhoto(tester, 'Add a cover photo');

    expect(uploader.picks, [(camera: true, maxWidth: 2048.0)]);
    expect(_memoryImage(), findsOneWidget);
    expect(find.text('Change photo'), findsOneWidget);
  });

  testWidgets('Create session: closing the camera keeps the form as it was', (
    tester,
  ) async {
    await _open(tester, _FakeUploader(), '/create/new');

    await _takePhoto(tester, 'Add a cover photo');

    expect(_memoryImage(), findsNothing);
    expect(find.text('Add a cover photo'), findsOneWidget);
  });

  testWidgets('a device without a camera says so', (tester) async {
    final uploader = _FakeUploader(
      cameraError: PlatformException(code: 'no_available_camera'),
    );
    await _open(tester, uploader, '/create/new');

    await tester.tap(find.text('Add a cover photo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take photo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(
      find.text("Couldn't open the camera. Choose a photo."),
      findsOneWidget,
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgets('Edit profile: a photo from the camera is uploaded', (
    tester,
  ) async {
    final uploader = _FakeUploader(photo: _photo());
    await _open(tester, uploader, '/profile/edit');

    await _takePhoto(tester, 'Change photo');

    expect(uploader.picks, [(camera: true, maxWidth: 640.0)]);
    expect(uploader.uploads, [uploader.photo]);
  });

  testWidgets('a chosen profile photo is picked small, a cover is not', (
    tester,
  ) async {
    final profile = _FakeUploader(photo: _photo());
    await _open(tester, profile, '/profile/edit');
    await _takePhoto(tester, 'Change photo', from: 'Choose a photo');
    expect(profile.picks, [(camera: false, maxWidth: 640.0)]);

    await tester.pumpWidget(const SizedBox());
    final cover = _FakeUploader(photo: _photo());
    await _open(tester, cover, '/create/new');
    await _takePhoto(tester, 'Add a cover photo', from: 'Choose a photo');
    expect(cover.picks, [(camera: false, maxWidth: 2048.0)]);
  });
}
