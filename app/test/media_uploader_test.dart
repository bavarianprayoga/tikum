import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tikum/core/api/media_uploader.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';

/// Signs every upload, for the bucket of its purpose (uploads.md).
class _Transport implements ApiTransport {
  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async => {
    'bucket': switch ((body! as Map)['purpose']) {
      'avatar' => 'avatars',
      'session_cover' => 'session-covers',
      _ => 'chat-media',
    },
    'path': 'folder/file',
    'token': 'token',
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// An uploader whose Storage is at [port] on this computer.
  Future<ProgressMediaUploader> connect(int port) async {
    HttpOverrides.global = null; // real sockets
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('v_video_compressor'),
          (_) async => null,
        );
    await Supabase.initialize(
      url: 'http://127.0.0.1:$port',
      publishableKey: 'key',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
    addTearDown(Supabase.instance.dispose);
    final container = ProviderContainer(
      overrides: [
        apiProvider.overrideWithValue(TikumApi(live: _Transport())),
        mediaUploaderProvider.overrideWith(LiveMediaUploader.new),
      ],
    );
    addTearDown(container.dispose);
    return container.read(mediaUploaderProvider)! as ProgressMediaUploader;
  }

  final photo = PickedImage(Uint8List(8), 'image/jpeg');
  final isConnectionError = throwsA(
    isA<TikumApiException>().having(
      (e) => e.message,
      'message',
      connectionErrorMessage,
    ),
  );

  // Finding 2: the Storage client throws a ClientException here, which no
  // screen catches: Save as draft stayed busy for good.
  test('an upload that loses the connection is a connection error', () async {
    // Nothing listens on this port.
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    await server.close();
    final uploader = await connect(port);

    for (final onProgress in [null, (int sent, int total) {}]) {
      await expectLater(
        uploader.uploadWithProgress(
          photo,
          purpose: 'session_cover',
          onProgress: onProgress,
        ),
        isConnectionError,
      );
    }
  });

  // The Storage client waits for ever, and Save as draft with it.
  test('an upload that stalls is a connection error in the end', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((socket) => socket.listen((_) {})); // never answers
    final uploader = await connect(server.port);

    // A minute or more passes at once.
    final upload = runZoned(
      () => uploader.upload(photo, purpose: 'session_cover'),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, f) => parent.createTimer(
          zone,
          duration < const Duration(minutes: 1)
              ? duration
              : const Duration(milliseconds: 300),
          f,
        ),
      ),
    );
    await expectLater(
      upload.timeout(const Duration(seconds: 10)),
      isConnectionError,
    );
  });

  // Storage keeps a raw PUT without the header as no-cache, so its CDN asks
  // for the file again on every download.
  test('covers and profile photos may be cached, chat media not', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final puts = <(String bucket, String? cacheControl)>[];
    server.listen((request) async {
      await request.drain<void>();
      puts.add((
        request.uri.pathSegments.reversed.elementAt(2),
        request.headers.value('cache-control'),
      ));
      await request.response.close();
    });
    final uploader = await connect(server.port);
    final folder = await Directory.systemTemp.createTemp('tikum_upload');
    addTearDown(() => folder.delete(recursive: true));
    final file = await File('${folder.path}/video.mp4').writeAsBytes([1, 2]);
    final video = PickedVideo(
      path: file.path,
      thumbnail: photo,
      durationMs: 1000,
      width: 720,
      height: 1280,
      sizeBytes: 2,
    );

    for (final (media, purpose) in [
      (photo, 'session_cover'),
      (photo, 'avatar'),
      (photo, 'chat_media'),
      (video, 'chat_media'),
    ]) {
      await uploader.uploadWithProgress(
        media,
        purpose: purpose,
        onProgress: (_, _) {},
      );
    }

    expect(puts, [
      ('session-covers', 'max-age=3600'),
      ('avatars', 'max-age=3600'),
      ('chat-media', null),
      ('chat-media', null),
    ]);
  });
}
