import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/api/media_uploader.dart';
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/local_store.dart';
import 'package:tikum/core/models/models.dart' show ChatMessage;
import 'package:tikum/core/providers.dart';
import 'package:tikum/main.dart' show userStore;

import 'auth_state_test.dart' show FakeGateway;
import 'chat_server.dart';

/// Stores each upload under a numbered path; [discard]ed videos are listed.
class _Uploader extends Fake implements MediaUploader {
  final uploads = <PickedMedia>[];

  /// Uploads wait for this.
  Completer<void>? hold;
  final discarded = <String>[];

  @override
  Future<String> upload(
    PickedMedia media, {
    required String purpose,
    Map<String, String> fields = const {},
    UploadProgress? onProgress,
  }) async {
    uploads.add(media);
    await hold?.future;
    return '${fields['message_id']}/${uploads.length}';
  }

  @override
  void discard(PickedVideo video) => discarded.add(video.path);
}

void main() {
  late Directory root;
  late ChatServer server;
  late _Uploader uploader;
  setUp(() {
    root = Directory.systemTemp.createTempSync('tikum_outbox');
    server = ChatServer(3);
    uploader = _Uploader();
  });
  // Windows doesn't delete a file that is still being written.
  final stores = <LocalStore>[];
  tearDown(() async {
    await Future.wait([for (final s in stores) s.close()]);
    stores.clear();
    root.deleteSync(recursive: true);
  });

  final outbox = chatOutboxProvider(ChatServer.room);

  /// The app, started on what the last run left on the device.
  (ProviderContainer, LocalStore) start() {
    final store = LocalStore(root, 'u-alvin', keeps: true);
    stores.add(store);
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: server.backend, live: server),
        ),
        unsentStoreProvider.overrideWithValue(store),
        mediaUploaderProvider.overrideWithValue(uploader),
      ],
    );
    addTearDown(container.dispose);
    container.listen(outbox, (_, _) {});
    return (container, store);
  }

  /// Until [done]: the files are real, so this takes real time.
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
  }

  Iterable<Object?> posted() => [
    for (final (method, path, body) in server.writes)
      if (method == 'POST' && path.endsWith('/messages')) (body! as Map)['id'],
  ];

  /// The files the device keeps, by what their name has in it.
  Iterable<File> files(String part) => root
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.contains(part) && !f.path.endsWith('.tmp'));

  /// What is kept was written days ago.
  void age() {
    final kept = files('chat_outbox').single;
    kept.writeAsStringSync(
      kept.readAsStringSync().replaceFirst(
        RegExp('"written_at":"[^"]*"'),
        '"written_at":"2025-11-01T08:00:00+07:00"',
      ),
    );
  }

  final photo = PickedImage(Uint8List.fromList([1, 2, 3]), 'image/jpeg');
  final poster = PickedImage(Uint8List.fromList([6]), 'image/jpeg');

  // Android closing the app lost what wasn't sent.
  test('a message the app closed on comes back as not sent, and goes out '
      'with its id once it is sent again', () async {
    final clip = File('${root.path}/small.mp4')..writeAsBytesSync([4, 5]);
    server.hold = Completer<void>(); // the POST never answers
    final (first, store) = start();
    first
        .read(outbox.notifier)
        .send(
          'On my way',
          device: [
            photo,
            PickedVideo(
              path: clip.path,
              thumbnail: poster,
              durationMs: 9000,
              width: 720,
              height: 1280,
              sizeBytes: 2,
            ),
          ],
        );
    await until(
      () =>
          posted().isNotEmpty &&
          files('chat_outbox').isNotEmpty &&
          files('chat_media').length == 3,
    );
    final id = first.read(outbox).single.id;
    expect(uploader.uploads, hasLength(3)); // photo, video, its poster
    await store.close();
    first.dispose();
    clip.deleteSync(); // as the uploader does when the app starts
    age();
    server.clear();

    server.hold = null;
    final (second, _) = start();
    await until(() => second.read(outbox).isNotEmpty);
    final kept = second.read(outbox).single;
    expect((kept.id, kept.text), (id, 'On my way'));
    expect(kept.isFailed, isTrue);
    expect((kept.device[0] as PickedImage).bytes, [1, 2, 3]);
    final video = kept.device[1] as PickedVideo;
    expect(File(video.path).readAsBytesSync(), [4, 5]);
    await pumpEventQueue();
    expect(posted(), isEmpty); // not by itself

    second.read(outbox.notifier).retry(id);
    await until(() => !second.read(outbox).any((o) => o.isFailed));
    await until(() => posted().isNotEmpty);
    expect(posted(), [id]);
    expect(uploader.uploads, hasLength(3)); // the files are already there

    // Sent: nothing of it is left on the device.
    await until(
      () => files('chat_outbox').isEmpty && files('chat_media').isEmpty,
    );
  });

  /// A photo that is uploaded, but whose message isn't sent, in an app that
  /// closed. Storage has dropped the upload since.
  Future<String> photoLeft() async {
    server.offline = true;
    final (first, store) = start();
    first.read(outbox.notifier).send('', device: [photo]);
    await until(
      () =>
          first.read(outbox).single.isFailed &&
          files('chat_outbox').isNotEmpty &&
          files('chat_media').isNotEmpty,
    );
    final id = first.read(outbox).single.id;
    await store.close();
    first.dispose();
    age();
    server
      ..offline = false
      ..deletedFiles.add('$id/1')
      ..clear();
    return id;
  }

  test('a photo that Storage dropped goes up again, on one tap', () async {
    final id = await photoLeft();
    final (second, _) = start();
    await until(() => second.read(outbox).isNotEmpty);
    second.read(outbox.notifier).retry(id);
    await until(() => second.read(outbox).single.status == OutgoingStatus.sent);
    expect(uploader.uploads, hasLength(2));
    expect(server.ids.last, id);
    await until(
      () => files('chat_outbox').isEmpty && files('chat_media').isEmpty,
    );
  });

  test('a photo whose file is gone fails with a reason, before anything is '
      'uploaded', () async {
    final id = await photoLeft();
    files('chat_media').single.deleteSync();
    uploader.uploads.clear();

    final (second, _) = start();
    await until(() => second.read(outbox).isNotEmpty);
    second.read(outbox.notifier).retry(id);
    await until(() => second.read(outbox).single.error != null);
    expect(second.read(outbox).single.isFailed, isTrue);
    expect(
      second.read(outbox).single.error,
      "This photo or video isn't on your phone anymore",
    );
    expect(uploader.uploads, isEmpty);
    expect(server.ids, isNot(contains(id)));
  });

  // Android empties the cache folder when storage runs low, and "Clear
  // cache" does too; the copies of answers in it also get too old.
  test('what is not sent outlives the cache, until signing out', () async {
    final cache = Directory('${root.path}/cache')..createSync();
    final kept = Directory('${root.path}/unsent');
    ProviderContainer run() {
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          apiProvider.overrideWithValue(
            TikumApi(backend: server.backend, live: server),
          ),
          authProvider.overrideWith(
            () => AuthNotifier(const Ready(sampleUserId)),
          ),
          userStore(localStoreProvider, cache),
          userStore(unsentStoreProvider, kept, keeps: true),
        ],
      );
      addTearDown(container.dispose);
      container.listen(outbox, (_, _) {});
      return container;
    }

    server.offline = true;
    final first = run();
    first.read(outbox.notifier).send('See you there');
    first.read(chatDraftProvider(ChatServer.room))
      ..text.text = 'And'
      ..keep();
    await until(
      () => files('chat_outbox').isNotEmpty && files('chat_draft').isNotEmpty,
    );
    first.dispose();
    cache.deleteSync(recursive: true);
    for (final f in files('chat_')) {
      f.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 90)));
    }

    final second = run();
    await until(() => second.read(outbox).isNotEmpty);
    expect(second.read(outbox).single.text, 'See you there');
    final draft = second.read(chatDraftProvider(ChatServer.room));
    await until(() => draft.text.text.isNotEmpty);
    expect(draft.text.text, 'And');

    await second.read(authProvider.notifier).signOut();
    await until(() => !kept.existsSync() && !cache.existsSync());
  });

  // Set new password signs out and in again: a reset link opened by someone
  // signed in took what they had written with it.
  test('a reset link leaves what is not sent', () async {
    final kept = Directory('${root.path}/unsent');
    final gateway = FakeGateway()..userId = sampleUserId;
    final app = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: server.backend, live: server),
        ),
        authProvider.overrideWith(
          () => AuthNotifier(const Ready(sampleUserId), gateway),
        ),
        userStore(unsentStoreProvider, kept, keeps: true),
      ],
    );
    addTearDown(app.dispose);
    app.listen(outbox, (_, _) {});
    server.offline = true;
    app.read(outbox.notifier).send('See you there');
    await until(
      () => files('chat_outbox').isNotEmpty && app.read(outbox).single.isFailed,
    );

    gateway.recovery.add(null);
    await until(() => app.read(authProvider) is SettingPassword);
    app.read(outbox);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await app.read(authProvider.notifier).setNewPassword('password123');
    await until(() => app.read(outbox).isNotEmpty);
    expect(app.read(outbox).single.text, 'See you there');

    // Left without a new password, it is a sign-out like any other.
    gateway.recovery.add(null);
    await until(() => app.read(authProvider) is SettingPassword);
    app.read(outbox);
    await app.read(authProvider.notifier).signOut();
    app.read(outbox);
    await until(() => !kept.existsSync());
  });

  test("another account's reset link doesn't open what is not sent", () async {
    final kept = Directory('${root.path}/unsent');
    final gateway = FakeGateway()..userId = sampleUserId;
    final app = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: server.backend, live: server),
        ),
        authProvider.overrideWith(
          () => AuthNotifier(const Ready(sampleUserId), gateway),
        ),
        userStore(unsentStoreProvider, kept, keeps: true),
      ],
    );
    addTearDown(app.dispose);
    app.listen(outbox, (_, _) {});
    server.offline = true;
    app.read(outbox.notifier).send('See you there');
    await until(
      () => files('chat_outbox').isNotEmpty && app.read(outbox).single.isFailed,
    );

    gateway
      ..userId = 'u-next'
      ..recovery.add(null);
    await until(() => app.read(authProvider) is SettingPassword);
    app.read(outbox);
    await app.read(authProvider.notifier).setNewPassword('password123');
    app.read(outbox);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(app.read(authProvider), const Ready('u-next'));
    expect(app.read(outbox), isEmpty);
  });

  // Closed in the middle of a copy, a video's half took up storage until
  // signing out: its message never writes that file again.
  test('a half-written file is gone the next time the app opens', () async {
    final folder = Directory('${root.path}/u-alvin')..createSync();
    final half = File('${folder.path}/chat_media%2Fx%2F0.tmp')
      ..writeAsBytesSync([1]);
    final whole = File('${folder.path}/chat_media%2Fx%2F1')
      ..writeAsBytesSync([1, 2]);
    start();
    await until(() => !half.existsSync());
    expect(whole.existsSync(), isTrue);
  });

  // A reset link for another account keeps the app's state.
  test('a message still uploading when another account signs in is not sent '
      'as theirs', () async {
    final next = ChatServer(3);
    List<Override> account(ChatServer of) => [
      apiProvider.overrideWithValue(TikumApi(backend: of.backend, live: of)),
      mediaUploaderProvider.overrideWithValue(uploader),
    ];
    final app = ProviderContainer(
      retry: (_, _) => null,
      overrides: account(server),
    );
    addTearDown(app.dispose);
    app.listen(outbox, (_, _) {});
    final hold = uploader.hold = Completer<void>();
    app.read(outbox.notifier).send('From the last one', device: [photo]);
    await pumpEventQueue();
    expect(uploader.uploads, hasLength(1));

    app.updateOverrides(account(next));
    app.read(outbox.notifier).send('From the next one');
    hold.complete();
    await pumpEventQueue();

    Iterable<Object?> sent(ChatServer of) => [
      for (final (method, path, body) in of.writes)
        if (method == 'POST' && path.endsWith('/messages'))
          (body! as Map)['content'],
    ];
    expect(sent(server), isEmpty);
    expect(sent(next), ['From the next one']);
  });

  test(
    'a message the chat has before its answer is lost leaves no files',
    () async {
      server.loseAnswers = true;
      final hold = server.hold = Completer<void>();
      final (app, _) = start();
      app.read(outbox.notifier).send('', device: [photo]);
      await until(() => posted().isNotEmpty && files('chat_media').isNotEmpty);

      final id = posted().single! as String;
      app.read(outbox.notifier).forget([
        ChatMessage.fromJson(server.message(id), meId: 'u-alvin'),
      ]);
      expect(app.read(outbox), isEmpty);
      hold.complete();
      await until(
        () => files('chat_media').isEmpty && files('chat_outbox').isEmpty,
      );
    },
  );

  // The loaded messages may start after it: they never name it then.
  test('a sent message further back than the loaded ones is dropped', () async {
    final (app, _) = start();
    final chat = chatMessagesProvider(ChatServer.room);
    app.read(outbox.notifier).send('Hello');
    await until(() => app.read(outbox).single.status == OutgoingStatus.sent);
    for (var i = 0; i < 40; i++) {
      server.write('u-tika', 'Later $i');
    }
    final loaded = await app.read(chat.future);
    expect(loaded.any((m) => m.content == 'Hello'), isFalse);
    app.read(outbox.notifier).forget(loaded);
    expect(app.read(outbox), isEmpty);
  });
}
