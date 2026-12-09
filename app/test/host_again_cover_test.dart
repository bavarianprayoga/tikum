import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/media_uploader.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/main.dart';

import 'test_app.dart';

/// Records the requests on live routes and answers them from the sample
/// backend, so the screens behave as on the API.
class _RecordingTransport implements ApiTransport {
  _RecordingTransport(this._backend);

  final SampleBackend _backend;
  final calls = <(String, String, Object?)>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) {
    calls.add((method, path, body));
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// A device uploader: the path it returns is in the session's folder, as
/// the API picks it (uploads.md).
class _FakeUploader implements MediaUploader {
  final fetched = <String>[];
  final uploads = <Map<String, String>>[];

  @override
  Future<PickedImage?> pickImage() async => null;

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
    // A real JPEG, so Image.memory can decode the preview.
    return PickedImage(
      File('assets/images/sessions/board-game-night.jpg').readAsBytesSync(),
      'image/jpeg',
    );
  }

  @override
  Future<String> upload(
    PickedMedia media, {
    required String purpose,
    Map<String, String> fields = const {},
  }) async {
    uploads.add({'purpose': purpose, ...fields});
    return '${fields['session_id']}/copy.jpg';
  }
}

void main() {
  testWidgets('Host again copies the cover into the new session instead of '
      "attaching the old session's path", (tester) async {
    tester.view.physicalSize = const Size(1236, 2751);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final backend = fileBackedBackend();
    final transport = _RecordingTransport(backend);
    final uploader = _FakeUploader();

    await tester.pumpWidget(
      ProviderScope(
        retry: tikumRetry,
        overrides: [
          apiProvider.overrideWithValue(
            TikumApi(backend: backend, live: transport),
          ),
          mediaUploaderProvider.overrideWithValue(uploader),
          authProvider.overrideWith(
            () => AuthNotifier(const AuthState(signedIn: true)),
          ),
          fixedLocation(),
        ],
        child: const TikumApp(),
      ),
    );
    await tester.pumpAndSettle();

    // s1: Board Game Night, hosted by the signed-in user, with a cover.
    GoRouter.of(tester.element(find.byType(Scaffold).first))
        .go('/create/new?hostAgain=s1');
    await tester.pumpAndSettle();
    transport.calls.clear();

    await tester.tap(find.text('Create session').last);
    await tester.pumpAndSettle();

    final posts = transport.calls.where(
      (c) => c.$1 == 'POST' && c.$2 == '/sessions',
    );
    expect(posts, hasLength(1));
    final newId = Uri.parse(
      transport.calls
          .firstWhere((c) => c.$1 == 'PATCH' && c.$2.startsWith('/sessions/'))
          .$2,
    ).pathSegments.last;
    for (final c in transport.calls.where((c) => c.$1 == 'PATCH')) {
      final cover = (c.$3 as Map?)?['cover_photo_path'] as String?;
      if (cover != null) expect(cover, startsWith('$newId/'));
    }
    expect(uploader.uploads.single, {
      'purpose': 'session_cover',
      'session_id': newId,
    });
    expect(find.text('Create session'), findsNothing);
  });
}
