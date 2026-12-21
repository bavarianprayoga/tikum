import 'dart:async';
import 'dart:io';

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
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/features/chats/chat_screen.dart';

import 'sheet_dismissal.dart';
import 'test_app.dart';

/// Records the requests on live routes and answers them from the sample
/// backend.
class _RecordingTransport implements ApiTransport {
  _RecordingTransport(this._backend);

  final SampleBackend _backend;
  final calls = <(String, String, Object?)>[];

  /// The next message sends fail with these, in order.
  final failures = <Object>[];

  /// Message sends wait for this to complete.
  Completer<void>? holdSend;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    calls.add((method, path, body));
    if (method == 'POST' && path.endsWith('/messages')) {
      if (failures.isNotEmpty) throw failures.removeAt(0);
      await holdSend?.future;
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

final _jpeg = File('assets/images/sessions/board-game-night.jpg')
    .readAsBytesSync();

/// A new picked photo each time, as the device picker gives.
PickedImage get _photo => PickedImage(_jpeg, 'image/jpeg');

/// A 1080p video as picked: not compressed yet, with its poster frame.
PickedVideo _video({
  String path = 'clip.mp4',
  int seconds = 42,
  int sizeBytes = 90000000,
}) => PickedVideo(
  path: path,
  thumbnail: _photo,
  durationMs: seconds * 1000,
  width: 1920,
  height: 1080,
  sizeBytes: sizeBytes,
);

/// The device picker returns two photos (one from the camera), or [next];
/// compressing gives a 720p `small-` file of a quarter of the size, once
/// [hold] completes, measuring [compressedMs] when set; uploads land in
/// the message's folder (uploads.md: chat_media) once [holdUpload]
/// completes, except the [failUploadAt]th one, which throws
/// [uploadFailure].
class _FakeUploader implements MediaUploader {
  List<PickedMedia>? next;
  Completer<void>? hold;
  int? compressedMs;
  Completer<void>? holdUpload;
  int failUploadAt = 0;
  Object uploadFailure = const TikumApiException(
    0,
    "Couldn't upload. Try again.",
  );
  int _uploadCalls = 0;
  final picks = <({MediaSource source, int limit})>[];
  final compressed = <PickedVideo>[];
  final discarded = <String>[];
  final uploads = <(PickedMedia, Map<String, String>)>[];

  @override
  Future<PickedImage?> pickImage() async => _photo;

  @override
  Future<List<PickedMedia>> pickMedia(
    MediaSource source, {
    required int limit,
  }) async {
    picks.add((source: source, limit: limit));
    return next ??
        switch (source) {
          MediaSource.photoCamera => [_photo],
          MediaSource.videoCamera => [_video()],
          MediaSource.library => [_photo, _photo],
        };
  }

  @override
  Future<PickedVideo?> compressVideo(PickedVideo video) async {
    compressed.add(video);
    await hold?.future;
    return PickedVideo(
      path: 'small-${video.path}',
      thumbnail: video.thumbnail,
      durationMs: compressedMs ?? video.durationMs,
      width: 1280,
      height: 720,
      sizeBytes: video.sizeBytes ~/ 4,
    );
  }

  @override
  void discard(PickedVideo video) => discarded.add(video.path);

  @override
  Future<PickedImage?> fetchImage(String url) async => null;

  @override
  Future<String> upload(
    PickedMedia media, {
    required String purpose,
    Map<String, String> fields = const {},
  }) async {
    if (++_uploadCalls == failUploadAt) throw uploadFailure;
    await holdUpload?.future;
    uploads.add((media, {'purpose': purpose, ...fields}));
    final ext = media is PickedVideo ? 'mp4' : 'jpg';
    return '${fields['chat_room_id']}/${fields['message_id']}/'
        '${uploads.length}.$ext';
  }
}

/// A thumbnail in the composer tray (the chat has photo bubbles too).
Finder _inTray(Pattern label) => find.descendant(
  of: find.byType(TikumComposer),
  matching: find.bySemanticsLabel(label),
);

final _sendButton = find.byWidgetPredicate(
  (w) => w is TikumIcon && w.icon == TikumIcons.send,
);

Future<void> _chooseFromLibrary(WidgetTester tester) async {
  await tester.tap(
    find.bySemanticsLabel('Attach photos, videos or a location'),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Choose photos or videos'));
  await tester.pumpAndSettle();
}

/// The POST /chats/c-s1/messages bodies.
Iterable<Map<Object?, Object?>> _sends(_RecordingTransport transport) => [
  for (final (method, path, body) in transport.calls)
    if (method == 'POST' && path == '/chats/c-s1/messages') body! as Map,
];

/// Bubbles of messages that weren't sent / are still on their way.
final _failed = find.byWidgetPredicate(
  (w) => w is TikumChatBubble && w.status == TikumMessageStatus.failed,
);
final _pending = find.byWidgetPredicate(
  (w) => w is TikumChatBubble && w.status == TikumMessageStatus.pending,
);

/// Taps the message that wasn't sent, then [action] in its sheet, and lets
/// any toast leave.
Future<void> _onNotSent(WidgetTester tester, String action) async {
  await tester.tap(
    find.descendant(of: _failed, matching: find.byType(InkWell)).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(action));
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

/// The single POST /chats/c-s1/messages body.
Map<Object?, Object?> _sentMessage(_RecordingTransport transport) =>
    _sends(transport).single;

Future<(_RecordingTransport, _FakeUploader)> _pumpChat(
  WidgetTester tester,
) async {
  final backend = fileBackedBackend();
  final transport = _RecordingTransport(backend);
  final uploader = _FakeUploader();
  final router = GoRouter(
    initialLocation: '/chat/c-s1',
    routes: [
      // Where the chat is left to.
      GoRoute(path: '/', builder: (context, state) => const SizedBox()),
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
          TikumApi(backend: backend, live: transport),
        ),
        mediaUploaderProvider.overrideWithValue(uploader),
      ],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return (transport, uploader);
}

void main() {
  // app-structure.md § Photos and videos: picked items go to a tray above
  // the field, and Send sends them in one message.
  testWidgets('chosen photos fill the tray and go in one message', (
    tester,
  ) async {
    final (transport, uploader) = await _pumpChat(tester);

    await _chooseFromLibrary(tester);

    expect(uploader.picks.single, (source: MediaSource.library, limit: 10));
    expect(_inTray('Photo 1'), findsOneWidget);
    expect(_inTray('Photo 2'), findsOneWidget);
    expect(uploader.uploads, isEmpty); // nothing is sent before Send

    await tester.tap(_sendButton);
    await tester.pumpAndSettle();

    final body = _sentMessage(transport);
    expect(body['attachments'], hasLength(2));
    final messageIds = {for (final u in uploader.uploads) u.$2['message_id']};
    expect(messageIds, {body['id']});
  });

  testWidgets('camera choice closes by drag and scrim', (tester) async {
    await _pumpChat(tester);
    await checkSheetDismissal(tester, () async {
      await tester.tap(
        find.bySemanticsLabel('Attach photos, videos or a location'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Take photo or video'));
    });
  });

  testWidgets('Take photo or video takes a photo or records a video', (
    tester,
  ) async {
    final (_, uploader) = await _pumpChat(tester);

    for (final choice in ['Take photo', 'Record video']) {
      await tester.tap(
        find.bySemanticsLabel('Attach photos, videos or a location'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Take photo or video'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(choice));
      await tester.pumpAndSettle();
    }

    expect(uploader.picks.map((p) => p.source), [
      MediaSource.photoCamera,
      MediaSource.videoCamera,
    ]);
    expect(_inTray('Photo 1'), findsOneWidget);
    expect(_inTray('Video 2, 0:42'), findsOneWidget);
  });

  // The round button beside an empty field is the camera: it goes straight
  // to Take photo / Record video.
  testWidgets('the camera button beside the empty field takes a photo', (
    tester,
  ) async {
    final (_, uploader) = await _pumpChat(tester);
    expect(find.bySemanticsLabel('Send'), findsNothing);

    await tester.tap(find.bySemanticsLabel('Camera'));
    await tester.pumpAndSettle();
    expect(find.text('Choose photos or videos'), findsNothing);
    await tester.tap(find.text('Take photo'));
    await tester.pumpAndSettle();

    expect(uploader.picks.single.source, MediaSource.photoCamera);
    expect(_inTray('Photo 1'), findsOneWidget);
    // With something to send it is Send.
    expect(find.bySemanticsLabel('Camera'), findsNothing);
    expect(find.bySemanticsLabel('Send'), findsOneWidget);
  });

  // chats.md § POST /chats/{id}/messages: videos are 1–60 s.
  testWidgets('a video over a minute is refused before anything is '
      'compressed or uploaded', (tester) async {
    final (transport, uploader) = await _pumpChat(tester);
    uploader.next = [_video(seconds: 61), _photo];

    await _chooseFromLibrary(tester);

    expect(find.text('Choose a video up to 1 minute long'), findsOneWidget);
    expect(uploader.compressed, isEmpty);
    expect(_inTray('Photo 1'), findsOneWidget); // the photo still goes in
    expect(_inTray(RegExp('^Video')), findsNothing);

    await tester.pump(const Duration(seconds: 5)); // the toast leaves
    await tester.pumpAndSettle();
    await tester.tap(_sendButton);
    await tester.pumpAndSettle();

    expect(uploader.uploads.single.$1, isA<PickedImage>());
    expect(_sentMessage(transport)['attachments'], hasLength(1));
  });

  testWidgets('a video still over 50 MB after compressing is refused', (
    tester,
  ) async {
    final (_, uploader) = await _pumpChat(tester);
    uploader.next = [_video(sizeBytes: 4 * (maxChatMediaBytes + 1))];

    await _chooseFromLibrary(tester);

    expect(uploader.compressed, hasLength(1));
    expect(find.text('Choose a video under 50 MB'), findsOneWidget);
    expect(_inTray(RegExp('^Video')), findsNothing);
    expect(uploader.discarded, ['small-clip.mp4']); // its file is deleted
  });

  testWidgets('a compressed video is deleted once sent or removed, or when '
      'the chat closes', (tester) async {
    final (_, uploader) = await _pumpChat(tester);
    uploader.next = [_video(path: 'a.mp4'), _video(path: 'b.mp4')];
    await _chooseFromLibrary(tester);

    await tester.tap(find.bySemanticsLabel('Remove item 1'));
    await tester.pumpAndSettle();
    expect(uploader.discarded, ['small-a.mp4']);

    await tester.tap(_sendButton);
    await tester.pumpAndSettle();
    expect(uploader.discarded, ['small-a.mp4', 'small-b.mp4']);

    uploader.next = [_video(path: 'c.mp4')];
    await _chooseFromLibrary(tester);
    // One more still compressing when the chat closes.
    uploader
      ..next = [_video(path: 'd.mp4')]
      ..hold = Completer<void>();
    await tester.tap(find.bySemanticsLabel('Add more'));
    await tester.pump();
    expect(uploader.compressed.last.path, 'd.mp4');

    await tester.pumpWidget(const SizedBox());
    expect(uploader.discarded.last, 'small-c.mp4');
    uploader.hold!.complete();
    await tester.pump();
    expect(uploader.discarded, [
      'small-a.mp4',
      'small-b.mp4',
      'small-c.mp4',
      'small-d.mp4',
    ]);
  });

  // uploads.md, architecture.md § Uploads: the compressed MP4 and its JPEG
  // poster each get a POST /uploads into the message's folder.
  testWidgets('a video is compressed, its poster uploaded, and its fields '
      'sent', (tester) async {
    final (transport, uploader) = await _pumpChat(tester);
    uploader.next = [_video(seconds: 60)];

    await _chooseFromLibrary(tester);

    expect(uploader.compressed.single.path, 'clip.mp4');
    expect(_inTray('Video 1, 1:00'), findsOneWidget);

    await tester.tap(_sendButton);
    await tester.pumpAndSettle();

    final body = _sentMessage(transport);
    final id = body['id'];
    final (video, videoFields) = uploader.uploads[0];
    final (poster, posterFields) = uploader.uploads[1];
    expect((video as PickedVideo).path, 'small-clip.mp4');
    expect(poster, same(video.thumbnail));
    for (final fields in [videoFields, posterFields]) {
      expect(fields, {
        'purpose': 'chat_media',
        'chat_room_id': 'c-s1',
        'message_id': id,
      });
    }
    expect(body['attachments'], [
      {
        'file_path': 'c-s1/$id/1.mp4',
        'media_type': 'video',
        'duration_seconds': 60,
        'thumbnail_path': 'c-s1/$id/2.jpg',
        'width': 1280,
        'height': 720,
      },
    ]);
  });

  // Re-encoding can nudge the length: the checked original's is sent, as
  // the API refuses duration_seconds over 60.
  testWidgets('a video that passed the minute check is sent with its '
      'original length', (tester) async {
    final (transport, uploader) = await _pumpChat(tester);
    uploader
      ..next = [_video(seconds: 60)]
      ..compressedMs = 61000;

    await _chooseFromLibrary(tester);
    expect(_inTray('Video 1, 1:00'), findsOneWidget);
    await tester.tap(_sendButton);
    await tester.pumpAndSettle();

    expect(_sentMessage(transport)['attachments'], [
      allOf(
        containsPair('duration_seconds', 60),
        containsPair('width', 1280),
        containsPair('height', 720),
      ),
    ]);
  });

  /// Taps Send, then lets the toast of a failure leave.
  Future<void> send(WidgetTester tester) async {
    await tester.tap(_sendButton);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  // architecture.md § Uploads: retry with the same id; the files are
  // already there.
  testWidgets('a message that was not sent is sent again with the same id '
      'and no new uploads; the next message gets a new id', (tester) async {
    final (transport, uploader) = await _pumpChat(tester);
    uploader.next = [_photo, _video()];
    await _chooseFromLibrary(tester);

    transport.failures.add(const SocketException('offline'));
    await send(tester);
    expect(uploader.uploads, hasLength(3)); // photo, video, its poster
    expect(_failed, findsOneWidget);
    expect(_inTray(RegExp('^(Photo|Video)')), findsNothing); // the tray is free
    expect(uploader.discarded, isEmpty); // kept for Send again

    await _onNotSent(tester, 'Send again');
    expect(uploader.uploads, hasLength(3));
    expect(_failed, findsNothing);
    expect(uploader.discarded, ['small-clip.mp4']);

    await tester.enterText(find.byType(TextField), 'Thanks');
    await tester.pump();
    await send(tester);

    final ids = [for (final body in _sends(transport)) body['id']];
    expect(ids, hasLength(3));
    expect(ids[1], ids[0]);
    expect(ids[2], isNot(ids[0]));
  });

  testWidgets('a retry after the poster upload failed keeps the uploaded '
      'video', (tester) async {
    final (transport, uploader) = await _pumpChat(tester);
    uploader
      ..next = [_video()]
      ..failUploadAt = 2; // the video goes up, its poster fails
    await _chooseFromLibrary(tester);

    await send(tester);
    expect(_sends(transport), isEmpty);
    await _onNotSent(tester, 'Send again');

    expect(
      [for (final (media, _) in uploader.uploads) media is PickedVideo],
      [true, false],
    );
    final body = _sentMessage(transport);
    expect(body['attachments'], [
      containsPair('thumbnail_path', 'c-s1/${body['id']}/2.jpg'),
    ]);
  });

  // chats.md: a lost response can hide a stored first try; a retry that
  // differs from it gets 409 MESSAGE_ID_CONFLICT.
  testWidgets('after MESSAGE_ID_CONFLICT Send again uses a new id and '
      'uploads again', (tester) async {
    final (transport, uploader) = await _pumpChat(tester);
    uploader.next = [_photo, _video()];
    await _chooseFromLibrary(tester);
    transport.failures.addAll([
      const SocketException('offline'),
      const TikumApiException(
        409,
        'That message id is taken.',
        code: 'MESSAGE_ID_CONFLICT',
      ),
    ]);

    await send(tester); // dropped
    await _onNotSent(tester, 'Send again'); // the same id: 409
    await _onNotSent(tester, 'Send again'); // a new id

    final ids = [for (final body in _sends(transport)) body['id']];
    expect(ids, hasLength(3));
    expect(ids[1], ids[0]);
    expect(ids[2], isNot(ids[0]));
    expect(uploader.uploads, hasLength(6));
    expect(
      {
        for (final (_, fields) in uploader.uploads.skip(3))
          fields['message_id'],
      },
      {ids[2]},
    );
    expect(_failed, findsNothing);
  });

  // A message that wasn't sent has an alert button beside it: Send again.
  testWidgets('the alert beside a message that was not sent sends it again', (
    tester,
  ) async {
    final (transport, _) = await _pumpChat(tester);
    transport.failures.add(const SocketException('offline'));
    await tester.enterText(find.byType(TextField), 'Running late');
    await tester.pump();
    await send(tester);

    expect(_failed, findsOneWidget);
    final bubble = tester.widget<TikumChatBubble>(_failed);
    expect(bubble.pending, isFalse); // full opacity
    expect(bubble.onRetry, isNotNull);
    final retry = find.bySemanticsLabel('Not sent. Send again');
    expect(retry, findsOneWidget);
    expect(tester.getSize(retry), const Size(48, 48));
    // Left of the bubble.
    expect(
      tester.getCenter(retry).dx,
      lessThan(tester.getTopLeft(find.text('Running late')).dx),
    );

    await tester.tap(retry);
    await tester.pumpAndSettle();

    final ids = [for (final body in _sends(transport)) body['id']];
    expect(ids, hasLength(2));
    expect(ids[1], ids[0]);
    expect(_failed, findsNothing);
    expect(find.bySemanticsLabel('Not sent. Send again'), findsNothing);
  });

  // Like WhatsApp: the message shows at once and the next can be written
  // meanwhile; the API sets sent_at on storing, so they go out in order.
  testWidgets('a message shows at once, the composer is free while it goes '
      'out, and the next one waits its turn', (tester) async {
    final (transport, uploader) = await _pumpChat(tester);
    uploader.next = [_video()];
    await _chooseFromLibrary(tester);
    await tester.enterText(find.byType(TextField), 'Our court');
    await tester.pump();

    final hold = transport.holdSend = Completer<void>();
    await tester.tap(_sendButton);
    await tester.pump();
    await tester.pump();
    expect(uploader.uploads, hasLength(2)); // uploaded; the POST waits
    expect(_pending, findsOneWidget);
    expect(
      find.text('Our court'),
      findsOneWidget,
    ); // its bubble; the field is empty
    expect(_inTray(RegExp('^Video')), findsNothing);

    await tester.enterText(find.byType(TextField), 'See you there');
    await tester.pump();
    await tester.tap(_sendButton);
    await tester.pump();
    expect(_pending, findsNWidgets(2));
    expect(_sends(transport), hasLength(1));

    final callsBefore = transport.calls.length;
    int reloads() => [
      for (final (method, path, _) in transport.calls.skip(callsBefore))
        if (method == 'GET' && path == '/chats/c-s1/messages') path,
    ].length;

    // The first is stored while the second still waits: no reload yet.
    final holdSecond = transport.holdSend = Completer<void>();
    hold.complete();
    await tester.pumpAndSettle();
    expect(_sends(transport), hasLength(2));
    expect(_pending, findsOneWidget);
    expect(uploader.discarded, ['small-clip.mp4']);
    expect(reloads(), 0);

    holdSecond.complete();
    await tester.pumpAndSettle();

    expect(
      [for (final body in _sends(transport)) body['content']],
      ['Our court', 'See you there'],
    );
    expect(_pending, findsNothing);
    // Each is shown once: the stored copy replaces the outbox's.
    expect(find.text('See you there'), findsOneWidget);
    expect(reloads(), 1); // one for both messages
  });

  testWidgets('a message that was not sent says why, and Delete message '
      'removes it with its video file', (tester) async {
    final (transport, uploader) = await _pumpChat(tester);
    uploader.next = [_video()];
    await _chooseFromLibrary(tester);
    transport.failures.add(
      const TikumApiException(
        409,
        "This chat is archived, so you can't send messages",
        code: 'CHAT_ARCHIVED',
      ),
    );

    await tester.tap(_sendButton);
    await tester.pumpAndSettle();
    expect(
      find.text("This chat is archived, so you can't send messages"),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await _onNotSent(tester, 'Delete message');
    expect(_failed, findsNothing);
    expect(find.bySemanticsLabel('Video 1'), findsNothing);
    expect(uploader.discarded, ['small-clip.mp4']);
    expect(_sends(transport), hasLength(1));
  });

  testWidgets('a send whose upload ends after the chat was left is still '
      'posted, and its video deleted after', (tester) async {
    final (transport, uploader) = await _pumpChat(tester);
    uploader.next = [_photo, _video()];
    await _chooseFromLibrary(tester);

    final hold = uploader.holdUpload = Completer<void>();
    await tester.tap(_sendButton);
    await tester.pump();
    GoRouter.of(tester.element(find.byType(ChatScreen))).go('/');
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsNothing);
    expect(_sends(transport), isEmpty);
    expect(uploader.discarded, isEmpty); // the video is still to upload

    hold.complete();
    await tester.pumpAndSettle();

    expect(_sentMessage(transport)['attachments'], hasLength(2));
    expect(uploader.discarded, ['small-clip.mp4']);
  });

  testWidgets('a failure that is not an API error is reported and the '
      'message can be sent again', (tester) async {
    final (transport, uploader) = await _pumpChat(tester);
    uploader
      ..next = [_video()]
      ..failUploadAt = 1
      ..uploadFailure = const FileSystemException('Cannot open file');
    await _chooseFromLibrary(tester);

    // The error isn't caught by the screen; it reaches this zone.
    final errors = <Object>[];
    await runZonedGuarded(
      () => tester.tap(_sendButton),
      (e, _) => errors.add(e),
    );
    await tester.pumpAndSettle();
    expect(errors.single, isA<FileSystemException>());

    await _onNotSent(tester, 'Send again');
    expect(_sentMessage(transport)['attachments'], hasLength(1));
  });

  // The outbox forgets a message once the chat's messages have it, so
  // unsending it doesn't bring the outbox's copy back.
  testWidgets('a message just sent can be unsent and stays gone', (
    tester,
  ) async {
    final (transport, _) = await _pumpChat(tester);
    await tester.enterText(find.byType(TextField), 'Wrong chat');
    await tester.pump();
    await tester.tap(_sendButton);
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Wrong chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unsend for everyone'));
    await tester.pumpAndSettle(); // the toast is in: its 4 s start now
    await tester.pump(const Duration(seconds: 5)); // Undo passes
    await tester.pumpAndSettle();

    expect(transport.calls.where((c) => c.$1 == 'DELETE'), hasLength(1));
    expect(find.text('Wrong chat'), findsNothing);
  });

  // chats.md: unsending is final, so Undo only delays the DELETE; leaving
  // the chat sends it at once.
  testWidgets('an unsend waiting for Undo is sent when the chat closes', (
    tester,
  ) async {
    final (transport, _) = await _pumpChat(tester);
    // m-s1-5: your message. The chat opens at its unread messages.
    const mine = "Yes, there's parking in front. See you at 7!";
    await tester.ensureVisible(find.text(mine));
    await tester.pumpAndSettle();
    await tester.longPress(find.text(mine));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unsend for everyone'));
    // The focus view closes first, then the unsend starts.
    await tester.pumpAndSettle();
    expect(find.text('Message unsent'), findsOneWidget);
    transport.calls.clear();

    await tester.pumpWidget(const SizedBox());

    expect(transport.calls, [('DELETE', '/chats/c-s1/messages/m-s1-5', null)]);
  });

  // Audit B1: a toast with an action stays forever by default, so the
  // DELETE has to wait for the toast to close, not for a timer of its own.
  Future<void> unsendMine(WidgetTester tester) async {
    const mine = "Yes, there's parking in front. See you at 7!";
    // The chat opens at its unread messages; mine is below them.
    await tester.ensureVisible(find.text(mine));
    await tester.pumpAndSettle();
    await tester.longPress(find.text(mine));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unsend for everyone'));
    await tester.pumpAndSettle(); // the toast is in: its 4 s start now
  }

  testWidgets('an unsend is sent once its toast hides by itself', (
    tester,
  ) async {
    final (transport, _) = await _pumpChat(tester);
    await unsendMine(tester);
    transport.calls.clear();

    await tester.pump(const Duration(seconds: 3));
    expect(transport.calls, isEmpty);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    // The bubble now reads "Message unsent" too: check the toast is gone.
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text('Message unsent'),
      ),
      findsNothing,
    );
    expect(transport.calls.first, (
      'DELETE',
      '/chats/c-s1/messages/m-s1-5',
      null,
    ));
  });

  testWidgets('Undo on the unsend toast keeps the message', (tester) async {
    final (transport, _) = await _pumpChat(tester);
    await unsendMine(tester);
    await tester.pump(const Duration(seconds: 3));
    transport.calls.clear();

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 10));

    expect(transport.calls.where((c) => c.$1 == 'DELETE'), isEmpty);
    expect(
      find.text("Yes, there's parking in front. See you at 7!"),
      findsOneWidget,
    );
  });

  // Audit B2: text typed while a message goes out isn't cleared with it.
  testWidgets('text typed while a send is in flight stays in the field', (
    tester,
  ) async {
    final (transport, _) = await _pumpChat(tester);
    final field = find.descendant(
      of: find.byType(TikumComposer),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, 'Hello');
    await tester.pump();
    final hold = transport.holdSend = Completer<void>();
    await tester.tap(_sendButton);
    await tester.pump();
    await tester.enterText(field, 'And more');

    hold.complete();
    await tester.pumpAndSettle();

    expect(_sentMessage(transport)['content'], 'Hello');
    expect(tester.widget<TextField>(field).controller!.text, 'And more');
  });

  // A stalled video upload fails as an upload error (a DioException), so
  // Send unlocks; 50 MB needs time on a slow connection.
  test('the streamed video upload has timeouts', () {
    expect(videoUploadOptions.connectTimeout, const Duration(seconds: 30));
    expect(videoUploadOptions.sendTimeout, const Duration(minutes: 5));
    expect(videoUploadOptions.receiveTimeout, const Duration(minutes: 1));
  });

  // UC-08 S-1: at most 10 items, photos and videos mixed.
  testWidgets('the mixed tray stops at 10 items', (tester) async {
    final (_, uploader) = await _pumpChat(tester);
    uploader.next = [for (var i = 0; i < 4; i++) _photo, _video(), _video()];

    await _chooseFromLibrary(tester);
    expect(find.bySemanticsLabel(RegExp(r'^Remove item')), findsNWidgets(6));

    // The picker is asked for the 4 left; more than that never goes in.
    uploader.next = [_video(), _photo, _photo, _photo, _photo, _video()];
    await tester.tap(find.bySemanticsLabel('Add more'));
    await tester.pumpAndSettle();

    expect(uploader.picks.map((p) => p.limit), [10, 4]);
    expect(find.bySemanticsLabel(RegExp(r'^Remove item')), findsNWidgets(10));
    expect(_inTray('Video 7, 0:42'), findsOneWidget);
    expect(uploader.compressed, hasLength(3));

    await tester.tap(find.bySemanticsLabel('Add more'));
    await tester.pumpAndSettle();

    expect(uploader.picks, hasLength(2));
    expect(find.text(tooManyAttachmentsMessage), findsOneWidget);
  });
}
