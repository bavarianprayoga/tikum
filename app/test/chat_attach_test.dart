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

import 'test_app.dart';

/// Records the requests on live routes and answers them from the sample
/// backend.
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

/// The device picker returns two photos; uploads land in the message's
/// folder (uploads.md: chat_media).
class _FakeUploader implements MediaUploader {
  final picks = <({bool camera, int limit})>[];
  final uploads = <Map<String, String>>[];

  PickedImage get _photo => PickedImage(
    File('assets/images/sessions/board-game-night.jpg').readAsBytesSync(),
    'image/jpeg',
  );

  @override
  Future<PickedImage?> pickImage() async => _photo;

  @override
  Future<List<PickedImage>> pickImages({
    required bool camera,
    required int limit,
  }) async {
    picks.add((camera: camera, limit: limit));
    return camera ? [_photo] : [_photo, _photo];
  }

  @override
  Future<PickedImage?> fetchImage(String url) async => null;

  @override
  Future<String> upload(
    PickedImage image, {
    required String purpose,
    Map<String, String> fields = const {},
  }) async {
    uploads.add({'purpose': purpose, ...fields});
    return '${fields['chat_room_id']}/${fields['message_id']}/'
        '${uploads.length}.jpg';
  }
}

/// A thumbnail in the composer tray (the chat has photo bubbles too).
Finder _inTray(String label) => find.descendant(
  of: find.byType(TikumComposer),
  matching: find.bySemanticsLabel(label),
);

final _sendButton = find.byWidgetPredicate(
  (w) => w is TikumIcon && w.icon == TikumIcons.send,
);

Future<(_RecordingTransport, _FakeUploader)> _pumpChat(
  WidgetTester tester,
) async {
  final backend = fileBackedBackend();
  final transport = _RecordingTransport(backend);
  final uploader = _FakeUploader();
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

    await tester.tap(find.bySemanticsLabel('Attach photos or videos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose photos or videos'));
    await tester.pumpAndSettle();

    expect(uploader.picks.single, (camera: false, limit: 10));
    expect(_inTray('Photo 1'), findsOneWidget);
    expect(_inTray('Photo 2'), findsOneWidget);
    expect(uploader.uploads, isEmpty); // nothing is sent before Send

    await tester.tap(_sendButton);
    await tester.pumpAndSettle();

    final post = transport.calls.singleWhere(
      (c) => c.$1 == 'POST' && c.$2 == '/chats/c-s1/messages',
    );
    final body = post.$3! as Map;
    expect(body['attachments'], hasLength(2));
    final messageIds = {for (final u in uploader.uploads) u['message_id']};
    expect(messageIds, {body['id']});
  });

  testWidgets('Take photo or video uses the camera', (tester) async {
    final (_, uploader) = await _pumpChat(tester);

    await tester.tap(find.bySemanticsLabel('Attach photos or videos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take photo or video'));
    await tester.pumpAndSettle();

    expect(uploader.picks.single.camera, isTrue);
    expect(_inTray('Photo 1'), findsOneWidget);
  });
}
