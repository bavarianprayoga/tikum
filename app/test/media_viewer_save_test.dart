import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/media_uploader.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/features/chats/media_viewer_screen.dart';

import 'test_app.dart';

/// Against the API: downloads come from the attachment's signed URL.
class _FakeUploader implements MediaUploader {
  final fetched = <String>[];

  @override
  Future<PickedImage?> pickImage({
    bool camera = false,
    double maxWidth = photoMaxWidth,
  }) async => null;

  @override
  Future<List<PickedMedia>> pickMedia(
    MediaSource source, {
    required int limit,
  }) async => const [];

  @override
  Future<PickedVideo?> compressVideo(PickedVideo video) async => null;

  @override
  void discard(PickedVideo video) {}

  @override
  Future<PickedImage?> fetchImage(String url) async {
    fetched.add(url);
    return PickedImage(Uint8List.fromList([1, 2, 3]), 'image/jpeg');
  }

  @override
  Future<String> upload(
    PickedMedia media, {
    required String purpose,
    Map<String, String> fields = const {},
    UploadProgress? onProgress,
  }) async => throw UnimplementedError();
}

void main() {
  testWidgets('Download shares the file fetched from its url', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final temp = Directory.systemTemp.createTempSync('tikum_share');
    addTearDown(() => temp.deleteSync(recursive: true));
    final shared = <Object?>[];
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => temp.path,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/share'),
      (call) async {
        shared.add(call.arguments);
        return 'dev.fluttercommunity.plus/share/success';
      },
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/share'),
        null,
      );
    });

    final uploader = _FakeUploader();
    final router = GoRouter(
      // m-s1-5 in Board Game Night has one photo (a-s1-5-1).
      initialLocation: '/media',
      routes: [
        GoRoute(
          path: '/media',
          builder: (context, state) =>
              const MediaViewerScreen(chatId: 'c-s1', messageId: 'm-s1-5'),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiProvider.overrideWithValue(fileBackedApi()),
          mediaUploaderProvider.overrideWithValue(uploader),
        ],
        child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('Save or share'));
    // share_plus writes the bytes to a temporary file: real I/O.
    for (var i = 0; i < 20 && shared.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();

    // The sample backend's url is the asset path; the API's is a signed URL.
    expect(uploader.fetched, ['assets/images/sessions/board-game-night.jpg']);
    expect(shared, hasLength(1));
    expect(find.text("Couldn't open this file"), findsNothing);
  });
}
