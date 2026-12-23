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

/// Signs every upload.
class _Transport implements ApiTransport {
  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async => {'bucket': 'covers', 'path': 's1/cover.jpg', 'token': 'token'};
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
}
