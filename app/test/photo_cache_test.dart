import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/image.dart';
import 'package:tikum/features/chats/media_viewer_screen.dart';

import 'test_app.dart';

const _signed = 'https://x.supabase.co/storage/v1/object/sign/chat-media/r/m/p';
const _public = 'https://x.supabase.co/storage/v1/object/public/avatars/u/p';

/// Storage: answers every link with [photo], or 400 when it has expired.
class _Storage extends Fake implements HttpClient {
  _Storage(this.photo);

  final Uint8List photo;
  final requests = <String>[];
  final expired = <String>{};

  /// Answers wait for this.
  Future<void>? hold;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requests.add('$url');
    final wait = hold;
    return _Request(() async {
      await wait;
      final gone = expired.contains('$url');
      return _Response(gone ? 400 : 200, gone ? Uint8List(0) : photo);
    });
  }
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this._answer);

  final Future<HttpClientResponse> Function() _answer;

  @override
  Future<HttpClientResponse> close() => _answer();
}

class _Response extends StreamView<List<int>> implements HttpClientResponse {
  _Response(this.statusCode, Uint8List bytes)
    : contentLength = bytes.length,
      super(Stream.value(bytes));

  @override
  final int statusCode;
  @override
  final int contentLength;
  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The sample backend with m-s1-5's photo behind a link signed anew in each
/// answer.
class _Signing implements ApiTransport {
  final SampleBackend _backend = fileBackedBackend();
  int signed = 0;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    final answer = await _backend.handle(
      method,
      path,
      query: query,
      body: body,
    );
    signed++;
    return _sign(answer);
  }

  Object? _sign(Object? json) => switch (json) {
    'assets/images/sessions/board-game-night.jpg' =>
      '$_signed.jpg?token=$signed',
    final Map<String, Object?> m => m.map((k, v) => MapEntry(k, _sign(v))),
    final List<Object?> l => [for (final v in l) _sign(v)],
    _ => json,
  };
}

/// A [width] x [height] PNG.
Future<Uint8List> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(const Color(0xFF3E715B), BlendMode.src);
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

/// Runs [body] with a [_Storage] behind every network photo.
void _testPhotos(
  String description,
  Future<void> Function(WidgetTester tester, _Storage storage) body,
) => testWidgets(description, (tester) async {
  final photo = await tester.runAsync(() => _png(1600, 1200));
  final storage = _Storage(photo!);
  debugNetworkImageHttpClientProvider = () => storage;
  imageCache
    ..clear()
    ..clearLiveImages();
  try {
    await body(tester, storage);
  } finally {
    debugNetworkImageHttpClientProvider = null;
  }
});

Future<void> _show(WidgetTester tester, Widget photo) => tester.pumpWidget(
  MaterialApp(
    theme: tikumTheme(),
    home: Center(child: SizedBox(width: 100, height: 100, child: photo)),
  ),
);

/// Lets the download and the decoding (real I/O) finish.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}

/// The picture on screen; null while there is none.
ui.Image? _picture(WidgetTester tester) => tester
    .widgetList<RawImage>(find.byType(RawImage))
    .map((r) => r.image)
    .nonNulls
    .firstOrNull;

void main() {
  _testPhotos('a chat photo signed again stays up and loads once', (
    tester,
    storage,
  ) async {
    await _show(tester, tikumImage('$_signed.jpg?token=1'));
    await _settle(tester);
    expect(_picture(tester), isNotNull);

    // The chat reloaded: the API signed the same file anew.
    await _show(tester, tikumImage('$_signed.jpg?token=2'));
    expect(_picture(tester), isNotNull, reason: 'the photo blanked');
    await _settle(tester);
    expect(storage.requests, ['$_signed.jpg?token=1']);
  });

  _testPhotos('a photo behind an expired link loads with the fresh one', (
    tester,
    storage,
  ) async {
    storage.expired.addAll(['$_signed.jpg?token=1', '$_signed.jpg?token=2']);
    await _show(tester, tikumImage('$_signed.jpg?token=1'));
    await _settle(tester);
    expect(_picture(tester), isNull);

    // The fresh link arrives while an expired one is still loading: that
    // one's failure mustn't stand for the photo.
    final answer = Completer<void>();
    storage.hold = answer.future;
    await _show(tester, tikumImage('$_signed.jpg?token=2'));
    await _show(tester, tikumImage('$_signed.jpg?token=3'));
    storage.hold = null;
    answer.complete();
    await _settle(tester);
    expect(_picture(tester), isNotNull);
    expect(storage.requests.last, '$_signed.jpg?token=3');
  });

  _testPhotos('a public photo with another query is another photo', (
    tester,
    storage,
  ) async {
    await _show(tester, tikumImage('$_public.jpg?v=1'));
    await _settle(tester);
    await _show(tester, tikumImage('$_public.jpg?v=2'));
    await _settle(tester);
    expect(storage.requests, ['$_public.jpg?v=1', '$_public.jpg?v=2']);
  });

  _testPhotos('a thumb is decoded for its area, sharp enough to cover it', (
    tester,
    storage,
  ) async {
    await _show(
      tester,
      tikumImage(
        '$_signed.jpg?token=1',
        fit: BoxFit.cover,
        decodeSize: const Size(100, 100),
      ),
    );
    await _settle(tester);
    final picture = _picture(tester)!;
    // 1600x1200 over 100x100 at 3 pixels each: the short side fills it.
    expect((picture.width, picture.height), (400, 300));
  });

  _testPhotos("the viewer opens on the chat's copy, then sharpens", (
    tester,
    storage,
  ) async {
    await _show(
      tester,
      const TikumMediaThumb(imagePath: '$_signed.jpg?token=0'),
    );
    await _settle(tester);
    final small = _picture(tester)!.width;
    expect(small, lessThan(1600));

    final answer = Completer<void>();
    storage.hold = answer.future;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiProvider.overrideWithValue(
            TikumApi(backend: fileBackedBackend(), live: _Signing()),
          ),
        ],
        child: MaterialApp(
          theme: tikumTheme(),
          home: const MediaViewerScreen(chatId: 'c-s1', messageId: 'm-s1-5'),
        ),
      ),
    );
    await _settle(tester);
    expect(_picture(tester)?.width, small, reason: 'blank while it loads');

    answer.complete();
    await _settle(tester);
    expect(_picture(tester)?.width, 1600);
  });
}
