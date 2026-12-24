import 'dart:async' show Completer;

import 'package:flutter/services.dart' show MethodCall, SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart';
import 'package:tikum/core/models/models.dart';
import 'package:tikum/core/providers.dart' show chatMessagesProvider;
import 'package:tikum/core/motion.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/menu.dart';
import 'package:tikum/features/chats/chat_screen.dart';

import 'chat_server.dart';
import 'test_app.dart';

const _tikaAsks = 'Coming to the Morning Run on Sunday?';
const _mine = 'Glad you came! See you next time.';

/// Answers from the sample backend; [unsent] comes back unsent in the
/// chat's messages (the sample backend leaves unsent messages out), or
/// [removed] by Tikum. While [hold] is open, requests that change something
/// (but marking read) wait.
class _Transport implements ApiTransport {
  _Transport(this._backend, {this.unsent, this.removed = false, this.hold});

  final SampleBackend _backend;
  final String? unsent;
  final bool removed;
  final Completer<void>? hold;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (hold != null && method != 'GET' && !path.endsWith('/read')) {
      await hold!.future;
    }
    final answer = await _backend.handle(
      method,
      path,
      query: query,
      body: body,
    );
    if (unsent == null || method != 'GET' || !path.endsWith('/messages')) {
      return answer;
    }
    final page = asJson(answer);
    final items = asJsonList(page['items']);
    return <String, Object?>{
      ...page,
      'items': <Object?>[
        for (final m in items)
          m['id'] == unsent
              ? <String, Object?>{
                  ...m,
                  'content': null,
                  'unsent_at': '2025-11-20T10:00:00+07:00',
                  'is_removed': removed,
                  'reactions': const <Object?>[],
                  'reply_to': null,
                }
              : m,
      ],
    };
  }
}

/// Chat [chatId] as Alvin; [unsent], [removed] and [hold] as in [_Transport].
/// [reduced] turns animations off.
Future<TikumApi> _pumpChat(
  WidgetTester tester,
  String chatId, {
  String? unsent,
  bool removed = false,
  Completer<void>? hold,
  bool reduced = false,
}) async {
  if (reduced) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  final backend = fileBackedBackend();
  final api = TikumApi(
    backend: backend,
    live: _Transport(backend, unsent: unsent, removed: removed, hold: hold),
  );
  final router = GoRouter(
    initialLocation: '/chat/$chatId',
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
      retry: tikumRetry,
      overrides: [apiProvider.overrideWithValue(api)],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return api;
}

/// Records the haptics (and any other platform call).
List<MethodCall> _recordPlatform(WidgetTester tester) {
  final calls = <MethodCall>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    calls.add(call);
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return calls;
}

bool _haptic(List<MethodCall> calls, String type) => calls.any(
  (c) => c.method == 'HapticFeedback.vibrate' && c.arguments == type,
);

Finder get _focus => find.byType(TikumMessageFocus);
Finder get _bar => find.byType(TikumReactionBar);

Finder _inBar(String emoji) =>
    find.descendant(of: _bar, matching: find.text(emoji));

/// The message's bubble in the list (the focus view's copy has no
/// semantics label).
Finder _live(String text) => find.byWidgetPredicate(
  (w) => w is TikumChatBubble && w.text == text && w.semanticsLabel != null,
);

/// The copy of the held message in the focus view.
Finder get _copy =>
    find.descendant(of: _focus, matching: find.byType(TikumChatBubble));

/// The part of [row]'s bubble that shows, its tail included: what the clips
/// around it leave.
Rect _shown(WidgetTester tester, Finder row) {
  final bubble = find.descendant(
    of: row,
    matching: find.byType(TikumSwipeToReply),
  );
  const tail = TikumBubbleShape.tailWidth;
  final own = tester.getRect(bubble);
  var shown = Rect.fromLTRB(
    own.left - tail,
    own.top,
    own.right + tail,
    own.bottom,
  );
  RenderObject child = tester.renderObject(bubble);
  for (var parent = child.parent; parent != null; parent = child.parent) {
    final clip = parent.describeApproximatePaintClip(child);
    if (clip != null) {
      shown = shown.intersect(
        MatrixUtils.transformRect(parent.getTransformTo(null), clip),
      );
    }
    child = parent;
  }
  return shown;
}

/// The opacity the list's row of [bubble] is drawn at (0 while held).
double _rowOpacity(WidgetTester tester, Finder bubble) => tester
    .widget<Opacity>(
      find.ancestor(of: bubble, matching: find.byType(Opacity)).first,
    )
    .opacity;

Finder get _chipInChat => find.descendant(
  of: find.byType(ChatScreen),
  matching: find.byType(TikumReactionChip),
);

/// '👍' texts outside the chat and the focus view: a flying emoji.
int _flying(String emoji) =>
    find.text(emoji).evaluate().length -
    find
        .descendant(of: find.byType(ChatScreen), matching: find.text(emoji))
        .evaluate()
        .length -
    find.descendant(of: _focus, matching: find.text(emoji)).evaluate().length;

void main() {
  testWidgets("holding someone else's message opens the focus view: six "
      'emoji above it, its actions below', (tester) async {
    final calls = _recordPlatform(tester);
    await _pumpChat(tester, 'c-dm-tika');

    await tester.longPress(find.text(_tikaAsks));
    await tester.pumpAndSettle();

    expect(_focus, findsOneWidget);
    expect(_haptic(calls, 'HapticFeedbackType.mediumImpact'), isTrue);
    expect([
      for (final t in tester.widgetList<Text>(
        find.descendant(of: _bar, matching: find.byType(Text)),
      ))
        t.data,
    ], reactionEmojis);
    for (final e in reactionEmojis) {
      expect(
        tester.getSize(find.bySemanticsLabel('React with $e')),
        const Size(48, 48),
      );
    }
    for (final label in [
      'Reply',
      'Copy text',
      'Delete for me',
      'Report message',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('Message info'), findsNothing);
    expect(find.text('Unsend for everyone'), findsNothing);
    // Report sits in the alert colour.
    final report = tester.widget<Text>(find.text('Report message'));
    expect(report.style?.color, TikumPalette.dark.alertText);

    // The copy is drawn where the message is, hidden in the list; the bar
    // sits above it on the sender's side, the menu below it.
    expect(_copy, findsOneWidget);
    expect(_rowOpacity(tester, _live(_tikaAsks)), 0);
    final bubble = tester.getRect(_copy);
    final bar = tester.getRect(_bar);
    expect(bar.bottom, lessThanOrEqualTo(bubble.top));
    expect(bar.left, closeTo(bubble.left, 1));
    expect(
      tester.getTopLeft(find.text('Reply')).dy,
      greaterThan(bubble.bottom),
    );
  });

  testWidgets('my message: Reply, Copy text, Message info, then Unsend and '
      'Delete for me; no Report', (tester) async {
    await _pumpChat(tester, 'c-dm-tika');

    await tester.longPress(find.text(_mine));
    await tester.pumpAndSettle();

    expect(_bar, findsOneWidget);
    for (final label in [
      'Reply',
      'Copy text',
      'Message info',
      'Unsend for everyone',
      'Delete for me',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('Report message'), findsNothing);
    final order = [
      for (final label in ['Message info', 'Unsend for everyone'])
        tester.getTopLeft(find.text(label)).dy,
    ];
    expect(order.first, lessThan(order.last));
    // On my side: the bar's right edge is the bubble's.
    expect(tester.getRect(_bar).right, closeTo(tester.getRect(_copy).right, 1));
  });

  testWidgets("someone else's unsent message has no emoji bar and only "
      'Delete for me', (tester) async {
    await _pumpChat(tester, 'c-dm-tika', unsent: 'm-dm-tika-3');

    await tester.longPress(find.text('Message unsent').first);
    await tester.pumpAndSettle();

    expect(_focus, findsOneWidget);
    expect(_bar, findsNothing);
    expect(find.text('Reply'), findsNothing);
    expect(find.text('Copy text'), findsNothing);
    expect(find.text('Delete for me'), findsOneWidget);
    expect(find.text('Report message'), findsNothing);
  });

  testWidgets('a message Tikum removed says so, and offers only Delete for '
      'me', (tester) async {
    await _pumpChat(tester, 'c-dm-tika', unsent: 'm-dm-tika-3', removed: true);
    expect(find.text('Message unsent'), findsNothing);

    await tester.longPress(find.text('Message removed by Tikum').first);
    await tester.pumpAndSettle();

    expect(find.text('Reply'), findsNothing);
    expect(find.text('Delete for me'), findsOneWidget);
  });

  testWidgets('my unsent message offers only Delete for me, on screen and '
      'to screen readers', (tester) async {
    await _pumpChat(tester, 'c-dm-tika', unsent: 'm-dm-tika-2');

    final bubble = tester.widget<TikumChatBubble>(
      find.byWidgetPredicate(
        (w) =>
            w is TikumChatBubble &&
            w.endedLine != null &&
            w.semanticsLabel != null,
      ),
    );
    expect(bubble.isMe, isTrue);
    expect(bubble.semanticsActions!.keys.map((a) => a.label), [
      'Delete for me',
    ]);
    // No ✓ ("Sent").
    expect(bubble.status, isNull);
    expect(bubble.semanticsLabel, 'You, ${bubble.time}, Message unsent');

    await tester.longPress(find.text('Message unsent').first);
    await tester.pumpAndSettle();

    expect(_focus, findsOneWidget);
    expect(_bar, findsNothing);
    for (final label in [
      'Reply',
      'Copy text',
      'Message info',
      'Unsend for everyone',
      'Report message',
    ]) {
      expect(find.text(label), findsNothing, reason: label);
    }
    expect(find.text('Delete for me'), findsOneWidget);
  });

  testWidgets('an unsent message deleted for me stays folded while its '
      'request is on its way', (tester) async {
    final hold = Completer<void>();
    await _pumpChat(tester, 'c-dm-tika', unsent: 'm-dm-tika-3', hold: hold);
    const line = 'Message unsent';

    await tester.longPress(find.text(line).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete for me'));
    await tester.pumpAndSettle(); // the toast is in: its 4 s start now
    expect(find.text('Message deleted for you'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Message deleted for you'), findsNothing);
    expect(find.text(line), findsNothing);

    // The list reloads while the hide request waits: the message is still
    // unsent there, and stays folded.
    ProviderScope.containerOf(tester.element(find.byType(ChatScreen)))
        .invalidate(chatMessagesProvider('c-dm-tika'));
    await tester.pumpAndSettle();
    expect(find.text(line), findsNothing);

    hold.complete();
    await tester.pumpAndSettle();
    expect(find.text(line), findsNothing);
  });

  testWidgets('on a short screen the whole menu stays on screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pumpChat(tester, 'c-dm-tika');

    await tester.longPress(find.text(_tikaAsks));
    await tester.pumpAndSettle();

    expect(_focus, findsOneWidget);
    for (final label in [
      'Reply',
      'Copy text',
      'Delete for me',
      'Report message',
    ]) {
      final row = tester.getRect(
        find
            .ancestor(
              of: find.descendant(of: _focus, matching: find.text(label)),
              matching: find.byType(InkWell),
            )
            .first,
      );
      expect(row.top, greaterThanOrEqualTo(0), reason: label);
      expect(row.left, greaterThanOrEqualTo(0), reason: label);
      expect(row.bottom, lessThanOrEqualTo(400), reason: label);
      expect(row.right, lessThanOrEqualTo(800), reason: label);
    }
  });

  // In landscape the menu rode up over the emoji.
  for (final mine in [true, false]) {
    testWidgets('in landscape the menu opens beside the emoji, on '
        '${mine ? 'my' : "someone else's"} message', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(952, 427)
        ..padding = const FakeViewPadding(top: 52, bottom: 24)
        ..viewPadding = const FakeViewPadding(top: 52, bottom: 24);
      addTearDown(tester.view.reset);
      final api = await _pumpChat(tester, 'c-dm-tika');

      final text = mine ? _mine : _tikaAsks;
      await tester.ensureVisible(find.text(text));
      await tester.pumpAndSettle();
      await tester.longPress(find.text(text));
      await tester.pumpAndSettle();

      final bar = tester.getRect(_bar);
      final menu = tester.getRect(find.byType(TikumMenuPanel));
      if (mine) {
        expect(menu.right, lessThanOrEqualTo(bar.left));
        expect(menu.left, greaterThanOrEqualTo(10));
      } else {
        expect(menu.left, greaterThanOrEqualTo(bar.right));
        expect(menu.right, lessThanOrEqualTo(942));
      }
      for (final e in reactionEmojis) {
        expect(_inBar(e).hitTestable(), findsOneWidget, reason: e);
      }
      final last = mine ? reactionEmojis.last : reactionEmojis.first;
      await tester.tap(_inBar(last));
      await tester.pumpAndSettle();
      final page = asJson(await api.get('/chats/c-dm-tika/messages'));
      final message = asJsonList(page['items'])
          .firstWhere((m) => m['content'] == text);
      expect(asJsonList(message['reactions']).single['emoji'], last);
    });
  }

  testWidgets('in landscape a held message shows its text beside the menu', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(952, 427)
      ..padding = const FakeViewPadding(top: 52, bottom: 24)
      ..viewPadding = const FakeViewPadding(top: 52, bottom: 24);
    addTearDown(tester.view.reset);
    await _pumpChat(tester, 'c-s13');

    // A name and "Forwarded" above the text.
    await tester.longPress(find.text('Bibs provided'));
    await tester.pumpAndSettle();
    final text = tester.getRect(
      find.descendant(of: _copy, matching: find.text('Bibs provided')),
    );
    final shown = _shown(tester, _copy);
    expect(shown.bottom, greaterThanOrEqualTo(text.bottom));
    expect(shown.bottom, lessThanOrEqualTo(427 - 24));
    expect(tester.getRect(_bar).bottom, lessThanOrEqualTo(shown.top));
    expect(tester.getRect(_bar).top, greaterThanOrEqualTo(52));
  });

  // A bubble wider than the emoji.
  for (final sender in ['u-alvin', 'u-tika']) {
    testWidgets('in landscape the menu leaves a wide message in view, from '
        '$sender', (tester) async {
      const text = 'Shall we meet at the gate?';
      final server = ChatServer(4)..write(sender, text);
      server.readBy('u-alvin');
      await pumpServerChat(tester, server);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(952, 427)
        ..padding = const FakeViewPadding(top: 52, bottom: 24)
        ..viewPadding = const FakeViewPadding(top: 52, bottom: 24);
      await tester.pumpAndSettle();

      await tester.longPress(find.text(text));
      await tester.pumpAndSettle();
      final bubble = tester.getRect(
        find.descendant(of: _copy, matching: find.byType(TikumSwipeToReply)),
      );
      final menu = tester.getRect(find.byType(TikumMenuPanel));
      expect(bubble.width, greaterThan(tester.getSize(_bar).width));
      expect(menu.overlaps(bubble), isFalse);
      expect(menu.left, greaterThanOrEqualTo(10));
      expect(menu.right, lessThanOrEqualTo(942));
    });
  }

  // My one-line message dropped 7 px in the first frame, and its tail, cut
  // in the list, came out.
  for (final (name, sender, text) in [
    ('my first', 'u-alvin', 'Mine'),
    ('my last', 'u-alvin', 'Mine again'),
    ('my reacted', 'u-alvin', 'Mine, liked'),
    ('my tall', 'u-alvin', 'Mine${'\nand more' * 22}'),
    ("someone's first", 'u-tika', 'Theirs'),
    ("someone's last", 'u-tika', 'Theirs again'),
    ("someone's reacted", 'u-tika', 'Theirs, liked'),
    ("someone's tall", 'u-tika', 'Theirs${'\nand more' * 22}'),
  ]) {
    testWidgets('$name message is lifted from where it is and put back there', (
      tester,
    ) async {
      final server = ChatServer(2)
        ..write(sender == 'u-alvin' ? 'u-tika' : 'u-alvin', 'Before');
      final kind = name.split(' ').last;
      if (kind == 'last') server.write(sender, 'First');
      final id = server.write(sender, text)['id']! as String;
      if (kind == 'reacted') server.react(id, 'u-tika', '👍');
      server.readBy('u-alvin');
      await pumpServerChat(tester, server);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(427, 952)
        ..padding = const FakeViewPadding(top: 52, bottom: 24)
        ..viewPadding = const FakeViewPadding(top: 52, bottom: 24);
      await tester.pumpAndSettle();
      final row = _live(text);
      final before = _shown(tester, row);
      final bubble = tester.getRect(
        find.descendant(of: row, matching: find.byType(TikumSwipeToReply)),
      );
      expect(before.width, bubble.width + 2 * TikumBubbleShape.tailWidth);

      final hold = await tester.startGesture(bubble.center);
      await tester.pump(const Duration(milliseconds: 510));
      expect(_focus, findsOneWidget);
      expect(_shown(tester, _copy), rectMoreOrLessEquals(before));
      await tester.pumpAndSettle();
      await hold.up();

      // The list takes over in the frame the view would be done.
      final exit = TikumMotion.exitOf(
        tester.element(_focus),
        TikumMotion.medium,
      );
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(exit - const Duration(milliseconds: 1));
      late Rect last;
      while (_focus.evaluate().isNotEmpty) {
        last = _shown(tester, _copy);
        await tester.pump(const Duration(microseconds: 20));
      }
      expect(last, rectMoreOrLessEquals(before, epsilon: 0.5));
    });
  }

  testWidgets('upright, the menu stays under the message on its side', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(427, 952)
      ..padding = const FakeViewPadding(top: 52, bottom: 24)
      ..viewPadding = const FakeViewPadding(top: 52, bottom: 24);
    addTearDown(tester.view.reset);
    await _pumpChat(tester, 'c-dm-tika');

    await tester.longPress(find.text(_mine));
    await tester.pumpAndSettle();
    final bar = tester.getRect(_bar);
    final menu = tester.getRect(find.byType(TikumMenuPanel));
    expect(menu.right, bar.right);
    // The bar, 8 px, the message, 8 px, the menu.
    final message = tester.getRect(
      find.ancestor(of: _copy, matching: find.byType(Positioned)).first,
    );
    expect(message.top, bar.bottom + 8);
    expect(menu.top, message.bottom + 8);
  });

  testWidgets('Back closes the focus view, and so does a tap outside', (
    tester,
  ) async {
    await _pumpChat(tester, 'c-dm-tika');

    await tester.longPress(find.text(_tikaAsks));
    await tester.pumpAndSettle();
    expect(_focus, findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_focus, findsNothing);
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(_rowOpacity(tester, _live(_tikaAsks)), 1);

    await tester.longPress(find.text(_tikaAsks));
    await tester.pumpAndSettle();
    // Left of everything the view draws (they keep 10 px from the edge).
    await tester.tapAt(const Offset(4, 400));
    await tester.pumpAndSettle();
    expect(_focus, findsNothing);
    expect(_rowOpacity(tester, _live(_tikaAsks)), 1);
    // Nothing ran.
    expect(find.text('Message deleted for you'), findsNothing);
  });

  testWidgets('an emoji flies to the bubble and its chip pops in; my '
      'current emoji removes it', (tester) async {
    final calls = _recordPlatform(tester);
    final api = await _pumpChat(tester, 'c-dm-tika');

    await tester.longPress(find.text(_tikaAsks));
    await tester.pumpAndSettle();
    await tester.tap(_inBar('👍'));
    await tester.pump();

    // The emoji is on its way; the chip waits for it, unseen.
    expect(_flying('👍'), 1);
    await tester.pump(const Duration(milliseconds: 200));
    expect(_flying('👍'), 1);
    expect(_chipInChat, findsOneWidget);
    expect(
      tester
          .widget<Opacity>(
            find
                .ancestor(of: _chipInChat, matching: find.byType(Opacity))
                .first,
          )
          .opacity,
      0,
    );
    expect(_haptic(calls, 'HapticFeedbackType.selectionClick'), isFalse);

    await tester.pumpAndSettle();
    expect(_flying('👍'), 0);
    expect(_focus, findsNothing);
    expect(
      find.descendant(of: _chipInChat, matching: find.text('👍')),
      findsOneWidget,
    );
    expect(_haptic(calls, 'HapticFeedbackType.selectionClick'), isTrue);
    var page = asJson(await api.get('/chats/c-dm-tika/messages'));
    var asked = asJsonList(page['items'])
        .firstWhere((m) => m['id'] == 'm-dm-tika-3');
    expect(asJsonList(asked['reactions']).single['emoji'], '👍');

    // Mine is tinted in the bar; picking it again removes it, no flight.
    await tester.longPress(find.text(_tikaAsks));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Remove reaction 👍'), findsOneWidget);
    await tester.tap(_inBar('👍'));
    await tester.pump();
    expect(_flying('👍'), 0);
    await tester.pumpAndSettle();
    expect(_chipInChat, findsNothing);
    page = asJson(await api.get('/chats/c-dm-tika/messages'));
    asked = asJsonList(page['items'])
        .firstWhere((m) => m['id'] == 'm-dm-tika-3');
    expect(asJsonList(asked['reactions']), isEmpty);
  });

  testWidgets('each message is one node for screen readers, with Reply, '
      'React, Forward, Pin, Message info and Delete for me', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pumpChat(tester, 'c-dm-tika');

    final theirs = tester.widget<TikumChatBubble>(_live(_tikaAsks));
    expect(theirs.semanticsActions!.keys.map((a) => a.label), [
      'Reply',
      'React',
      'Forward',
      'Pin',
      'Delete for me',
    ]);
    final theirsNode = find.bySemanticsLabel(
      RegExp('^Tika, \\d\\d:\\d\\d, ${RegExp.escape(_tikaAsks)}\$'),
    );
    expect(theirsNode, findsOneWidget);
    expect(
      tester.getSemantics(theirsNode),
      // ignore: deprecated_member_use, isSemantics needs every flag spelled out
      containsSemantics(
        hasLongPressAction: true,
        customActions: theirs.semanticsActions!.keys.toList(),
      ),
    );

    final mine = tester.widget<TikumChatBubble>(_live(_mine));
    expect(mine.semanticsActions!.keys.map((a) => a.label), [
      'Reply',
      'React',
      'Forward',
      'Pin',
      'Message info',
      'Delete for me',
    ]);
    expect(
      find.bySemanticsLabel(
        RegExp('^You, \\d\\d:\\d\\d, ${RegExp.escape(_mine)}, (Sent|Read)\$'),
      ),
      findsOneWidget,
    );

    // React opens the focus view.
    final react = theirs.semanticsActions!.entries
        .firstWhere((e) => e.key.label == 'React')
        .value;
    react();
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
    semantics.dispose();
  });

  testWidgets('reduced motion: the focus view fades in and out, and the chip '
      'fades in without a flight', (tester) async {
    await _pumpChat(tester, 'c-dm-tika', reduced: true);

    // Hold by hand: tester.longPress keeps pumping after the view opens, so
    // the 100 ms fade would be over before we look.
    final hold = await tester.startGesture(
      tester.getCenter(find.text(_tikaAsks)),
    );
    await tester.pump(const Duration(milliseconds: 510));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    // It only fades (≤ 100 ms): nothing grows or moves.
    final grow = tester.widget<Transform>(
      find.ancestor(of: _bar, matching: find.byType(Transform)).first,
    );
    expect(grow.transform.getMaxScaleOnAxis(), 1);
    await tester.pump(const Duration(milliseconds: 70));
    expect(_focus, findsOneWidget);
    expect(find.text('Reply'), findsOneWidget);
    await hold.up();
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump();
    expect(_focus, findsNothing);

    await tester.longPress(find.text(_tikaAsks));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(_inBar('❤️'));
    await tester.pump();
    expect(_flying('❤️'), 0);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump();
    expect(_focus, findsNothing);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: _chipInChat, matching: find.text('❤️')),
      findsOneWidget,
    );
  });
}
