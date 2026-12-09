import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/features/chats/media_viewer_screen.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'test_app.dart';

/// `video_player` without a device: records the videos it opens and
/// reports each as a 12 s portrait clip.
class _FakeVideoPlatform extends VideoPlayerPlatform
    with MockPlatformInterfaceMixin {
  final opened = <String?>[];
  final calls = <String>[];

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    opened.add(options.dataSource.uri);
    return opened.length;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream.value(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 12),
      size: const Size(1080, 1920),
    ),
  );

  @override
  Future<void> play(int playerId) async => calls.add('play');

  @override
  Future<void> pause(int playerId) async => calls.add('pause');

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {}

  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;

  @override
  Future<void> dispose(int playerId) async => calls.add('dispose');

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.expand();
}

_FakeVideoPlatform _installFakeVideoPlatform() {
  final platform = _FakeVideoPlatform();
  final previous = VideoPlayerPlatform.instance;
  VideoPlayerPlatform.instance = platform;
  addTearDown(() => VideoPlayerPlatform.instance = previous);
  return platform;
}

/// The sample backend with one video message, m-video, in c-s1. Its url
/// is [filePath], as the sample backend answers the file path as the url.
Future<SampleBackend> _backendWithVideo(String filePath) async {
  final backend = fileBackedBackend();
  await backend.handle(
    'POST',
    '/chats/c-s1/messages',
    body: {
      'id': 'm-video',
      'attachments': [
        {
          'file_path': filePath,
          'media_type': 'video',
          'thumbnail_path': 'assets/images/categories/games.jpg',
          'duration_seconds': 12,
          'width': 720,
          'height': 1280,
        },
      ],
    },
  );
  return backend;
}

Future<void> _pumpViewer(WidgetTester tester, SampleBackend backend) async {
  final router = GoRouter(
    initialLocation: '/media',
    routes: [
      GoRoute(
        path: '/media',
        builder: (context, state) =>
            const MediaViewerScreen(chatId: 'c-s1', messageId: 'm-video'),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiProvider.overrideWithValue(TikumApi(backend: backend))],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  // app-structure.md § Chat: videos open in the full-screen viewer.
  testWidgets('the viewer plays a video from its signed URL', (tester) async {
    final platform = _installFakeVideoPlatform();
    const url = 'https://storage.test/c-s1/m-video/clip.mp4';
    await _pumpViewer(tester, await _backendWithVideo(url));

    expect(platform.opened, isEmpty); // nothing loads before Play
    await tester.tap(find.bySemanticsLabel('Play video. Video 1 of 1'));
    await tester.pumpAndSettle();

    expect(platform.opened, [url]);
    expect(platform.calls.last, 'play');
    expect(find.byType(VideoPlayer), findsOneWidget);
    expect(find.byType(VideoProgressIndicator), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Pause video. Video 1 of 1'));
    await tester.pumpAndSettle();
    expect(platform.calls.last, 'pause');
  });

  testWidgets('a sample video, whose file is its poster, says it '
      "doesn't play", (tester) async {
    final platform = _installFakeVideoPlatform();
    await _pumpViewer(
      tester,
      await _backendWithVideo('assets/images/categories/games.jpg'),
    );

    await tester.tap(find.bySemanticsLabel('Play video. Video 1 of 1'));
    await tester.pumpAndSettle();

    expect(find.text("Sample videos don't play"), findsOneWidget);
    expect(platform.opened, isEmpty);
  });
}
