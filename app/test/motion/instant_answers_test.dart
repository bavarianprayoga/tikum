import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/media_uploader.dart' show photoParts;
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/models/models.dart' show ChatRoom;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/profile_widgets.dart';
import 'package:tikum/features/chats/inbox_screen.dart';
import 'package:tikum/features/users/other_profile_screen.dart';

import '../test_app.dart';

/// Answers from the sample backend. Once [gate] is set, everything but a GET
/// waits for it, then goes through, or fails when [refuse].
class _Gate implements ApiTransport {
  _Gate(this._backend);

  final SampleBackend _backend;
  Completer<void>? gate;
  bool refuse = false;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method != 'GET' && gate != null) {
      await gate!.future;
      if (refuse) throw const TikumApiException(0, 'No connection');
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

Future<_Gate> _pump(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  final transport = _Gate(backend);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: transport),
        ),
      ],
      child: MaterialApp.router(
        theme: tikumTheme(),
        routerConfig: GoRouter(
          routes: [GoRoute(path: '/', builder: (_, _) => screen)],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  transport.gate = Completer();
  return transport;
}

void main() {
  group('Add friend on a profile', () {
    testWidgets('says Requested before the server answers', (tester) async {
      final api = await _pump(
        tester,
        const OtherProfileScreen(userId: 'u-dita'),
      );
      final message = tester.getCenter(find.text('Message')).dx;
      await tester.tap(find.text('Add friend'));
      await tester.pumpAndSettle();
      expect(find.text('Requested'), findsOneWidget);
      expect(find.text('Friend request sent'), findsNothing);
      // The two buttons keep their places.
      expect(tester.getCenter(find.text('Message')).dx, message);
      expect(tester.getCenter(find.text('Requested')).dx, greaterThan(message));

      api.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Requested'), findsOneWidget);
      expect(find.text('Friend request sent'), findsOneWidget);
    });

    testWidgets('goes back when the server refuses', (tester) async {
      final api = await _pump(
        tester,
        const OtherProfileScreen(userId: 'u-dita'),
      );
      api.refuse = true;
      await tester.tap(find.text('Add friend'));
      await tester.pumpAndSettle();
      api.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Add friend'), findsOneWidget);
      expect(find.text('No connection'), findsOneWidget);
    });
  });

  // One stray tap on "Friends" used to unfriend.
  testWidgets('Friends on a profile asks before it unfriends', (tester) async {
    final api = await _pump(tester, const OtherProfileScreen(userId: 'u-raka'));
    await tester.tap(find.text('Friends'));
    await tester.pumpAndSettle();
    expect(find.text('Unfriend Raka?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Friends'), findsOneWidget);

    await tester.tap(find.text('Friends'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unfriend'));
    api.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Add friend'), findsOneWidget);
    expect(find.text('You unfriended Raka'), findsOneWidget);
  });

  group('Messages', () {
    List<ChatRoom> loaded(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(InboxScreen)))
            .read(chatsProvider)
            .value!;

    List<String> titles(WidgetTester tester) => [
      for (final row in tester.widgetList<TikumChatRow>(
        find.byType(TikumChatRow),
      ))
        row.title,
    ];

    Future<void> choose(WidgetTester tester, String chat, String label) async {
      await tester.longPress(find.text(chat));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    testWidgets('a pinned chat goes on top at once, and back when refused', (
      tester,
    ) async {
      final api = await _pump(tester, const Scaffold(body: InboxScreen()));
      final before = titles(tester);
      final chat = loaded(tester)
          .lastWhere((c) => !c.isPinned && !c.inArchivedSection)
          .title;
      expect(before.first, isNot(chat));

      await choose(tester, chat, 'Pin chat');
      expect(titles(tester).first, chat);

      api.refuse = true;
      api.gate!.complete();
      await tester.pumpAndSettle();
      expect(titles(tester), before);
      expect(find.text('No connection'), findsOneWidget);
    });

    testWidgets('an archived chat leaves at once', (tester) async {
      final api = await _pump(tester, const Scaffold(body: InboxScreen()));
      final chat = loaded(tester)
          .firstWhere((c) => !c.isPinned && !c.inArchivedSection)
          .title;
      final at = titles(tester).indexOf(chat);
      await choose(tester, chat, 'Archive chat');
      expect(titles(tester).indexOf(chat), greaterThan(at));
      api.gate!.complete();
      await tester.pumpAndSettle();
      expect(titles(tester).indexOf(chat), greaterThan(at));
    });
  });

  testWidgets('a card works, says the answer, and ignores the other button', (
    tester,
  ) async {
    final answer = Completer<bool>();
    var rejected = 0;
    await _pump(
      tester,
      Scaffold(
        body: TikumActionCard(
          categoryName: 'Automotive',
          categoryColor: TikumColors.category('automotive'),
          whenLabel: 'Sat',
          title: 'Car Meetup',
          time: '2m',
          message: 'Joko asks to join.',
          locationLine: 'The Breeze',
          feeLabel: 'Free',
          filled: 2,
          max: 10,
          secondaryLabel: 'Reject',
          secondaryAnswer: 'Rejected',
          onSecondary: () => rejected++,
          primaryLabel: 'Approve',
          primaryAnswer: 'Approved',
          onPrimary: () => answer.future,
        ),
      ),
    );
    TikumButton button(String label) =>
        tester.widget<TikumButton>(find.widgetWithText(TikumButton, label));

    final height = tester.getSize(find.byType(TikumActionCard)).height;
    await tester.tap(find.text('Approve'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(button('Approve').busy, isTrue);
    expect(button('Reject').onPressed, isNull);
    expect(rejected, 0);

    answer.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('Approved'), findsOneWidget);
    expect(find.text('Approve'), findsNothing);
    expect(tester.getSize(find.byType(TikumActionCard)).height, height);
  });

  group('a button with progress', () {
    testWidgets('says how far it is, takes no taps, then shows a check', (
      tester,
    ) async {
      var taps = 0;
      Widget build({double? progress, bool done = false}) => MaterialApp(
        theme: tikumTheme(),
        home: Scaffold(
          body: TikumButton(
            label: 'Create session',
            progress: progress,
            progressLabel: 'Adding your photo 40%',
            done: done,
            onPressed: () => taps++,
          ),
        ),
      );
      await tester.pumpWidget(build(progress: 0.4));
      await tester.pumpAndSettle();
      // Once on the empty part and once on the filled part.
      expect(find.text('Adding your photo 40%'), findsNWidgets(2));
      await tester.tap(find.byType(TikumButton));
      expect(taps, 0);

      await tester.pumpWidget(build(progress: 1, done: true));
      await tester.pumpAndSettle();
      expect(find.text('Adding your photo 40%'), findsNothing);
      expect(
        tester.getSize(find.byType(TikumButton)).height,
        48,
        reason: 'the button keeps its height',
      );
    });

    test('a photo goes up whole, in parts', () async {
      final photo = Uint8List.fromList([
        for (var i = 0; i < 70000; i++) i % 251,
      ]);
      final parts = await photoParts(photo).toList();
      expect([for (final p in parts) p.length], [32768, 32768, 4464]);
      expect([for (final p in parts) ...p], photo);
    });
  });
}
