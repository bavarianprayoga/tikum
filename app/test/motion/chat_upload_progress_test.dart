import 'dart:async';
import 'dart:io';

import 'package:flutter/rendering.dart' show RenderAnimatedOpacity;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/media_uploader.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/features/chats/chat_screen.dart';

import '../test_app.dart';

final _jpeg = File('assets/images/sessions/board-game-night.jpg')
    .readAsBytesSync();

/// Picks one photo; each upload reports 50%, waits for [hold], then 100%.
class _ProgressUploader implements ProgressMediaUploader {
  Completer<void>? hold;
  int uploads = 0;

  @override
  Future<PickedImage?> pickImage() async => PickedImage(_jpeg, 'image/jpeg');

  @override
  Future<List<PickedMedia>> pickMedia(
    MediaSource source, {
    required int limit,
  }) async => [PickedImage(_jpeg, 'image/jpeg')];

  @override
  Future<PickedVideo?> compressVideo(PickedVideo video) async => video;

  @override
  void discard(PickedVideo video) {}

  @override
  Future<PickedImage?> fetchImage(String url) async => null;

  @override
  Future<String> upload(
    PickedMedia media, {
    required String purpose,
    Map<String, String> fields = const {},
  }) => uploadWithProgress(media, purpose: purpose, fields: fields);

  @override
  Future<String> uploadWithProgress(
    PickedMedia media, {
    required String purpose,
    Map<String, String> fields = const {},
    UploadProgress? onProgress,
  }) async {
    uploads++;
    onProgress?.call(50, 100);
    await hold?.future;
    onProgress?.call(100, 100);
    return '${fields['chat_room_id']}/${fields['message_id']}/$uploads.jpg';
  }
}

/// The live routes, answered by the sample backend.
class _Passthrough implements ApiTransport {
  _Passthrough(this._backend);

  final SampleBackend _backend;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async => _backend.handle(method, path, query: query, body: body);
}

Future<_ProgressUploader> _pumpChat(
  WidgetTester tester, {
  bool reduced = false,
}) async {
  final backend = fileBackedBackend();
  final uploader = _ProgressUploader();
  final router = GoRouter(
    initialLocation: '/chat/c-s1',
    routes: [
      GoRoute(
        path: '/chat/:id',
        builder: (context, state) =>
            ChatScreen(chatId: state.pathParameters['id']!),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: _Passthrough(backend)),
        ),
        mediaUploaderProvider.overrideWithValue(uploader),
      ],
      child: MaterialApp.router(
        theme: tikumTheme(),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return uploader;
}

/// Picks one photo into the tray.
Future<void> _attachPhoto(WidgetTester tester) async {
  await tester.tap(
    find.bySemanticsLabel('Attach photos, videos or a location'),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Choose photos or videos'));
  await tester.pumpAndSettle();
}

final _bar = find.descendant(
  of: find.byType(TikumComposer),
  matching: find.byType(LinearProgressIndicator),
);

final _barFade = find.byKey(const ValueKey('composer-upload-progress'));

double _barOpacity(WidgetTester tester) =>
    tester.renderObject<RenderAnimatedOpacity>(_barFade).opacity.value;

Future<void> _tapSend(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel('Send'));
  await tester.pump();
  await tester.pump();
}

/// Bubbles still on their way.
final _pending = find.byWidgetPredicate(
  (w) => w is TikumChatBubble && w.status == TikumMessageStatus.pending,
);

void main() {
  testWidgets('progress bar appears and tracks the fraction', (tester) async {
    final uploader = await _pumpChat(tester);
    await _attachPhoto(tester);
    expect(tester.widget<AnimatedOpacity>(_barFade).opacity, 0);

    final hold = uploader.hold = Completer<void>();
    await _tapSend(tester);

    final bar = tester.widget<LinearProgressIndicator>(_bar);
    expect(bar.value, 0.5);
    expect(bar.minHeight, 2);
    expect(tester.widget<AnimatedOpacity>(_barFade).opacity, 1);
    // Along the composer's top edge.
    expect(
      tester.getTopLeft(_bar).dy,
      tester.getTopLeft(find.byType(TikumComposer)).dy,
    );
    expect(find.text('Uploading 1 of 1…'), findsOneWidget);

    hold.complete();
    await tester.pumpAndSettle();
  });

  // The outbox queues the next message, so Send isn't locked by the upload.
  testWidgets('Send stays free while uploading', (tester) async {
    final uploader = await _pumpChat(tester);
    await _attachPhoto(tester);
    final hold = uploader.hold = Completer<void>();
    await _tapSend(tester);
    expect(tester.widget<LinearProgressIndicator>(_bar).value, 0.5);

    await tester.enterText(
      find.descendant(
        of: find.byType(TikumComposer),
        matching: find.byType(TextField),
      ),
      'One more',
    );
    await tester.pump();
    await _tapSend(tester);
    expect(_pending, findsNWidgets(2));
    expect(uploader.uploads, 1);

    hold.complete();
    await tester.pumpAndSettle();
    expect(_pending, findsNothing);
    expect(uploader.uploads, 1);
  });

  testWidgets('bar fades out when done', (tester) async {
    final uploader = await _pumpChat(tester);
    await _attachPhoto(tester);
    final hold = uploader.hold = Completer<void>();
    await _tapSend(tester);
    await tester.pump(const Duration(milliseconds: 200));
    expect(_barOpacity(tester), 1);

    hold.complete();
    await tester.pump();
    await tester.pump();
    expect(tester.widget<AnimatedOpacity>(_barFade).opacity, 0);

    // Sample frames until the fade is part-way.
    var partWay = false;
    for (var i = 0; i < 20 && !partWay; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final o = _barOpacity(tester);
      partWay = o > 0 && o < 1;
    }
    expect(partWay, isTrue);

    await tester.pumpAndSettle();
    expect(_barOpacity(tester), 0);
  });

  testWidgets('reduced motion: the bar still shows', (tester) async {
    final uploader = await _pumpChat(tester, reduced: true);
    await _attachPhoto(tester);
    final hold = uploader.hold = Completer<void>();
    await _tapSend(tester);
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.widget<LinearProgressIndicator>(_bar).value, 0.5);
    expect(_barOpacity(tester), 1);
    expect(
      tester.getTopLeft(_bar).dy,
      tester.getTopLeft(find.byType(TikumComposer)).dy,
    );

    hold.complete();
    await tester.pumpAndSettle();
    expect(_barOpacity(tester), 0);
  });
}
