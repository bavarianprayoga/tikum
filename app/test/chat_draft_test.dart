import 'dart:async' show Completer;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/media_uploader.dart';
import 'package:tikum/core/clock.dart' show debugTikumNowOverride;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/features/chats/chat_screen.dart';

import 'chat_server.dart';

class _Uploader extends Fake implements MediaUploader {
  final discarded = <String>[];

  /// Compressing a video waits for this to complete.
  Completer<void>? hold;

  static final _photo = PickedImage(
    Uint8List.fromList([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, //
      0x49, 0x48, 0x44, 0x52, 0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, //
      0x1F, 0x15, 0xC4, 0x89, 0, 0, 0, 13, 0x49, 0x44, 0x41, 0x54, //
      0x78, 0x9C, 0x62, 0, 1, 0, 0, 5, 0, 1, 0x0D, 0x0A, 0x2D, 0xB4, //
      0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ]),
    'image/png',
  );

  static final video = PickedVideo(
    path: 'clip.mp4',
    thumbnail: _photo,
    durationMs: 9000,
    width: 720,
    height: 1280,
    sizeBytes: 10,
  );

  @override
  Future<List<PickedMedia>> pickMedia(
    MediaSource source, {
    required int limit,
  }) async => [_photo, video];

  @override
  Future<PickedVideo?> compressVideo(PickedVideo video) async {
    await hold?.future;
    return video;
  }

  @override
  void discard(PickedVideo video) => discarded.add(video.path);
}

/// A device store whose reads wait for [hold].
class _SlowStore extends MemoryStore {
  final hold = Completer<void>();

  @override
  Future<Object?> read(String key) async {
    await hold.future;
    return super.read(key);
  }
}

final _field = find.descendant(
  of: find.byType(TikumComposer),
  matching: find.byType(TextField),
);

String _written(WidgetTester tester) =>
    tester.widget<TextField>(_field).controller!.text;

void main() {
  late MemoryStore store;
  late _Uploader uploader;
  setUp(() {
    store = MemoryStore();
    uploader = _Uploader();
  });

  Future<ChatServer> open(WidgetTester tester, [ChatServer? server]) async {
    server ??= ChatServer(3)..readBy('u-alvin');
    await pumpServerChat(
      tester,
      server,
      overrides: [
        unsentStoreProvider.overrideWithValue(store),
        mediaUploaderProvider.overrideWithValue(uploader),
      ],
    );
    await tester.pumpAndSettle();
    return server;
  }

  // Audit P2: Back dropped the typed text and the picked photos.
  testWidgets('what was written and picked is still there after Back', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(
      find.bySemanticsLabel('Attach photos, videos or a location'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose photos or videos'));
    await tester.pumpAndSettle();
    await tester.enterText(_field, 'See you at the gate');
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_field, findsNothing);
    expect(uploader.discarded, isEmpty);

    openServerChat(tester);
    await tester.pumpAndSettle();
    expect(_written(tester), 'See you at the gate');
    expect(find.bySemanticsLabel(RegExp('^Remove item')), findsNWidgets(2));
  });

  testWidgets('a video still being prepared on Back joins the draft', (
    tester,
  ) async {
    final hold = uploader.hold = Completer<void>();
    await open(tester);
    await tester.tap(
      find.bySemanticsLabel('Attach photos, videos or a location'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose photos or videos'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    TikumComposer composer() => tester.widget(find.byType(TikumComposer));
    expect(composer().preparing, isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_field, findsNothing);

    // Open again before it's ready: Send still waits for it.
    openServerChat(tester);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect((composer().preparing, composer().onSend), (true, null));

    hold.complete();
    await tester.pumpAndSettle();
    expect(composer().preparing, isFalse);
    expect(composer().onSend, isNotNull);
    expect(find.bySemanticsLabel(RegExp('^Remove item')), findsNWidgets(2));
    expect(uploader.discarded, isEmpty);
  });

  // A second pick can start while the first one's videos are still read: the
  // first to be ready let the message go without the other.
  test('Send waits for the videos of both of two picks', () async {
    final draft = ChatDraft('c-dm-tika', store, uploader);
    Future<void> pick() => draft.addDevice([_Uploader.video], onRefused: fail);
    final one = uploader.hold = Completer<void>();
    final first = pick();
    final two = uploader.hold = Completer<void>();
    final second = pick();

    one.complete();
    await first;
    expect((draft.attachmentCount, draft.preparing), (1, true));
    two.complete();
    await second;
    expect((draft.attachmentCount, draft.preparing), (2, false));
  });

  testWidgets('a reply being written outlives the app, until it is sent', (
    tester,
  ) async {
    final server = await open(tester);
    await tester.longPress(find.text('Message 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reply'));
    await tester.pumpAndSettle();
    await tester.enterText(_field, 'Which gate?');
    await tester.pump();
    // Android may close a hidden app without another word.
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    final left = {...store.kept};
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }

    store = MemoryStore()..kept.addAll(left);
    await open(tester, server);
    expect(_written(tester), 'Which gate?');
    await tester.tap(find.bySemanticsLabel('Send'));
    await tester.pumpAndSettle();
    final body =
        server.writes.firstWhere((w) => w.$2.endsWith('/messages')).$3! as Map;
    expect((body['content'], body['reply_to_id']), ('Which gate?', 'm-2'));
    expect(store.kept.keys.where((k) => k.startsWith('chat_draft')), isEmpty);
  });

  testWidgets('Back asks before it drops a changed edit, and keeps the '
      'draft', (tester) async {
    final server = ChatServer(3)..write('u-alvin', 'Seee you');
    server.readBy('u-alvin');
    // A minute after it was sent.
    debugTikumNowOverride = DateTime.utc(2025, 11, 1, 0, 4);
    addTearDown(() => debugTikumNowOverride = null);
    await open(tester, server);
    await tester.enterText(_field, 'A draft');
    await tester.longPress(find.text('Seee you'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(_field, 'See you');
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(_written(tester), 'See you');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(_field, findsNothing);

    openServerChat(tester);
    await tester.pumpAndSettle();
    expect(_written(tester), 'A draft');
  });

  // Message on the profile behind the header opens the chat a second time.
  group('the same chat open twice', () {
    Future<void> openTwice(WidgetTester tester) async {
      GoRouter.of(tester.element(find.byType(ChatScreen))).push('/chat');
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen, skipOffstage: false), findsNWidgets(2));
    }

    Future<void> back(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    testWidgets('what was written on top is in the one under it, and kept', (
      tester,
    ) async {
      await open(tester);
      await openTwice(tester);
      await tester.enterText(_field, 'A long message');
      await tester.pump();
      await back(tester);
      expect(_written(tester), 'A long message');
      await back(tester);
      expect(_field, findsNothing);
      openServerChat(tester);
      await tester.pumpAndSettle();
      expect(_written(tester), 'A long message');
    });

    testWidgets('a draft continued on top replaces the one under it', (
      tester,
    ) async {
      store.kept['chat_draft/c-dm-tika'] = {
        'text': 'See you',
        'reply_to': null,
        'mentions': <String, Object?>{},
      };
      await open(tester);
      await openTwice(tester);
      expect(_written(tester), 'See you');
      await tester.enterText(_field, 'See you at the gate');
      await tester.pump();
      await back(tester);
      expect(_written(tester), 'See you at the gate');
    });

    // The page under it had put the draft aside for the edit, and brought it
    // back after it was sent.
    testWidgets('a draft sent on top stays gone when the one under it was '
        'editing', (tester) async {
      final server = ChatServer(3)..write('u-alvin', 'Seee you');
      server.readBy('u-alvin');
      debugTikumNowOverride = DateTime.utc(2025, 11, 1, 0, 4);
      addTearDown(() => debugTikumNowOverride = null);
      await open(tester, server);
      await tester.enterText(_field, 'A draft');
      await tester.longPress(find.text('Seee you'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await openTwice(tester);
      expect(_written(tester), 'A draft');
      await tester.tap(find.bySemanticsLabel('Send'));
      await tester.pumpAndSettle();
      await back(tester);
      expect(_written(tester), 'Seee you');
      await tester.tap(find.bySemanticsLabel('Cancel edit'));
      await tester.pumpAndSettle();
      expect(_written(tester), '');
    });
  });

  // The page underneath still had the draft, and kept it again as it closed.
  for (final (how, leave) in [
    ('going back through it', false),
    ('leaving both from the page between', true),
  ]) {
    testWidgets('a draft sent from the same chat on top is gone, $how', (
      tester,
    ) async {
      store.kept['chat_draft/c-dm-tika'] = {
        'text': 'See you',
        'reply_to': null,
        'mentions': <String, Object?>{},
      };
      await open(tester);
      expect(_written(tester), 'See you');
      final router = GoRouter.of(tester.element(find.byType(ChatScreen)));
      for (final page in ['/profile', '/chat']) {
        router.push(page);
        await tester.pumpAndSettle();
      }
      expect(_written(tester), 'See you');
      await tester.tap(find.bySemanticsLabel('Send'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_field, findsNothing);
      if (leave) {
        router.go('/');
      } else {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(_written(tester), '');
        await tester.binding.handlePopRoute();
      }
      await tester.pumpAndSettle();
      expect(store.kept.keys.where((k) => k.startsWith('chat_draft')), isEmpty);
      openServerChat(tester);
      await tester.pumpAndSettle();
      expect(_written(tester), '');
    });
  }

  testWidgets('leaving before the draft was read keeps it', (tester) async {
    final slow = store = _SlowStore();
    slow.kept['chat_draft/c-dm-tika'] = {
      'text': 'See you',
      'reply_to': null,
      'mentions': <String, Object?>{},
    };
    await open(tester);
    expect(_written(tester), '');
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_field, findsNothing);
    expect(slow.kept, contains('chat_draft/c-dm-tika'));

    openServerChat(tester);
    await tester.pumpAndSettle();
    slow.hold.complete();
    await tester.pumpAndSettle();
    expect(_written(tester), 'See you');
    // Emptied here, it's gone.
    await tester.enterText(_field, '');
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(slow.kept, isEmpty);
  });
}
