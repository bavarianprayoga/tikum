import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart';
import 'package:tikum/core/clock.dart';
import 'package:tikum/core/models/models.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/features/chats/chat_screen.dart';

import 'test_app.dart';

const _tikaAsks = 'Coming to the Morning Run on Sunday?';
const _mine = 'Glad you came! See you next time.';

/// Answers from the sample backend and records every request as
/// `METHOD /path` with its body. [rewrite] may change an answer.
class _Transport implements ApiTransport {
  _Transport(this._backend, this.rewrite);

  final SampleBackend _backend;
  final Object? Function(String call, Object? answer)? rewrite;
  final calls = <String>[];
  final bodies = <Object?>[];

  /// The bodies of the requests [call] (`METHOD /path`), in order.
  List<Object?> bodiesOf(String call) => [
    for (var i = 0; i < calls.length; i++)
      if (calls[i] == call) bodies[i],
  ];

  /// The requests whose `METHOD /path` starts with [prefix].
  List<String> startingWith(String prefix) => [
    for (final c in calls)
      if (c.startsWith(prefix)) c,
  ];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    calls.add('$method $path');
    bodies.add(body);
    final answer = await _backend.handle(
      method,
      path,
      query: query,
      body: body,
    );
    return rewrite?.call('$method $path', answer) ?? answer;
  }
}

/// Chat [chatId] as Alvin in the 412x917 frame, with stand-in profile and
/// session pages, on [backend] (a fresh sample one by default).
Future<_Transport> _pumpChat(
  WidgetTester tester,
  String chatId, {
  SampleBackend? backend,
  Object? Function(String call, Object? answer)? rewrite,
}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  backend ??= fileBackedBackend();
  final transport = _Transport(backend, rewrite);
  final router = GoRouter(
    initialLocation: '/chat/$chatId',
    routes: [
      GoRoute(
        path: '/chat/:id',
        builder: (context, state) => ChatScreen(
          key: ValueKey('chat-${state.pathParameters['id']}'),
          chatId: state.pathParameters['id']!,
        ),
      ),
      GoRoute(
        path: '/user/:id',
        builder: (context, state) =>
            Scaffold(body: Text('User page ${state.pathParameters['id']}')),
      ),
      GoRoute(
        path: '/session/:id',
        builder: (context, state) =>
            Scaffold(body: Text('Session page ${state.pathParameters['id']}')),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: transport),
        ),
        fixedLocation(),
      ],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return transport;
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(ChatScreen).first));

final _sendButton = find.byWidgetPredicate(
  (w) => w is TikumIcon && w.icon == TikumIcons.send,
);

/// Types [text] and sends it; the outbox posts it and the chat reloads.
Future<void> _send(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(_sendButton);
  await tester.pumpAndSettle();
}

/// Long-presses the text of message [text] in the list to open its focus
/// view.
Future<void> _hold(WidgetTester tester, String text) async {
  await tester.longPress(
    find.descendant(of: _live(text), matching: find.text(text)),
  );
  await tester.pumpAndSettle();
}

/// Closes the focus view without choosing.
Future<void> _closeFocus(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

/// Holds [text] and picks [action] in its menu.
Future<void> _choose(WidgetTester tester, String text, String action) async {
  await _hold(tester, text);
  await tester.tap(find.text(action));
  await tester.pumpAndSettle();
}

/// The message's bubble in the list (the focus view's copy has no
/// semantics label).
Finder _live(String text) => find.byWidgetPredicate(
  (w) => w is TikumChatBubble && w.text == text && w.semanticsLabel != null,
);

String _fieldText(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField)).controller!.text;

Finder get _pinnedBar => find.byType(TikumPinnedMessage);

Finder _onBar(String text) =>
    find.descendant(of: _pinnedBar, matching: find.text(text));

Finder get _suggestions => find.byKey(const ValueKey('mention-suggestions'));

/// The span of [text] inside the rich text that starts with [start].
TextSpan _span(WidgetTester tester, String start, String text) {
  final rich = tester
      .widgetList<RichText>(find.byType(RichText))
      .firstWhere((r) => r.text.toPlainText().startsWith(start));
  TextSpan? found;
  rich.text.visitChildren((span) {
    if (span is TextSpan && span.text == text) {
      found = span;
      return false;
    }
    return true;
  });
  return found!;
}

Map<String, Object?> _person(String id, String name) => {
  'id': id,
  'username': name.toLowerCase(),
  'name': name,
  'photo_path': null,
  'photo_url': null,
  'is_friend': false,
};

void main() {
  group('model', () {
    final sentAt = DateTime.parse('2025-11-14T19:00:00+07:00');
    ChatMessage text(String senderId, {String? unsentAt}) =>
        ChatMessage.fromJson({
          'id': 'm-1',
          'chat_room_id': 'c-1',
          'sender': _person(senderId, 'Alvin Wijaya'),
          'kind': 'text',
          'content': 'Hi',
          'sent_at': '2025-11-14T19:00:00+07:00',
          'unsent_at': unsentAt,
          'attachments': const <Object?>[],
          'reactions': const <Object?>[],
        }, meId: 'u-alvin');

    test('canEditAt: my text message for 15 minutes', () {
      final mine = text('u-alvin');
      expect(mine.canEditAt(sentAt.add(const Duration(minutes: 14))), isTrue);
      expect(mine.canEditAt(sentAt.add(const Duration(minutes: 15))), isFalse);
      expect(
        text('u-bima').canEditAt(sentAt.add(const Duration(minutes: 1))),
        isFalse,
      );
      expect(
        text(
          'u-alvin',
          unsentAt: '2025-11-14T19:01:00+07:00',
        ).canEditAt(sentAt.add(const Duration(minutes: 2))),
        isFalse,
      );
    });

    test('edited_at, is_forwarded and mentions are read', () {
      final m = ChatMessage.fromJson({
        'id': 'm-2',
        'chat_room_id': 'c-1',
        'sender': _person('u-bima', 'Bima Sakti'),
        'kind': 'text',
        'content': '@Alvin hi',
        'sent_at': '2025-11-14T19:00:00+07:00',
        'edited_at': '2025-11-14T19:03:00+07:00',
        'is_forwarded': true,
        'mentions': [_person('u-alvin', 'Alvin Wijaya')],
        'attachments': const <Object?>[],
        'reactions': const <Object?>[],
      }, meId: 'u-alvin');
      expect(m.isEdited, isTrue);
      expect(m.isForwarded, isTrue);
      expect(m.mentions.single.id, 'u-alvin');
    });

    test('message_pinned: "Bima pinned a message", "You pinned a message"', () {
      final line = ChatMessage.fromJson({
        'id': 'm-3',
        'chat_room_id': 'c-1',
        'sender': _person('u-bima', 'Bima Sakti'),
        'kind': 'system',
        'event': 'message_pinned',
        'content': null,
        'sent_at': '2025-11-14T19:00:00+07:00',
        'attachments': const <Object?>[],
        'reactions': const <Object?>[],
      });
      expect(line.systemLine, 'Bima pinned a message');
      final preview = MessagePreview.fromJson({
        'id': 'm-3',
        'sender_id': 'u-bima',
        'sender_name': 'Bima Sakti',
        'event': 'message_pinned',
        'sent_at': '2025-11-14T19:00:00+07:00',
      });
      expect(preview.text, 'Bima pinned a message');
      expect(preview.myEventText, 'You pinned a message');
    });
  });

  group('edit', () {
    testWidgets('Edit is offered for my recent message only', (tester) async {
      await _pumpChat(tester, 'c-dm-tika');
      await _send(tester, 'See you at 8');

      await _hold(tester, 'See you at 8');
      expect(find.text('Edit'), findsOneWidget);
      await _closeFocus(tester);

      // Sent on 8 Nov: long past 15 minutes.
      await _hold(tester, _mine);
      expect(find.text('Edit'), findsNothing);
      await _closeFocus(tester);

      await _hold(tester, _tikaAsks);
      expect(find.text('Edit'), findsNothing);
      await _closeFocus(tester);
    });

    testWidgets('edit mode fills the field; saving PATCHes the text and the '
        'bubble shows Edited', (tester) async {
      final transport = await _pumpChat(tester, 'c-dm-tika');
      await _send(tester, 'See you at 8');

      await _choose(tester, 'See you at 8', 'Edit');
      expect(find.text('Edit message'), findsOneWidget);
      expect(_fieldText(tester), 'See you at 8');
      expect(find.bySemanticsLabel('Save edit'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'See you at 9');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Save edit'));
      await tester.pumpAndSettle();

      final patches = transport.startingWith(
        'PATCH /chats/c-dm-tika/messages/',
      );
      expect(patches, hasLength(1));
      expect(transport.bodiesOf(patches.single).single, {
        'content': 'See you at 9',
      });
      expect(find.text('Edit message'), findsNothing);
      expect(_fieldText(tester), isEmpty);
      expect(find.text('See you at 9'), findsOneWidget);
      expect(find.text('Edited'), findsOneWidget);
      expect(
        tester.widget<TikumChatBubble>(_live('See you at 9')).semanticsLabel,
        contains('edited'),
      );
    });

    testWidgets('unchanged text only leaves edit mode; closing the bar '
        'empties the field', (tester) async {
      final transport = await _pumpChat(tester, 'c-dm-tika');
      await _send(tester, 'See you at 8');

      await _choose(tester, 'See you at 8', 'Edit');
      await tester.tap(find.bySemanticsLabel('Save edit'));
      await tester.pumpAndSettle();
      expect(transport.startingWith('PATCH '), isEmpty);
      expect(find.text('Edit message'), findsNothing);
      expect(_fieldText(tester), isEmpty);

      await _choose(tester, 'See you at 8', 'Edit');
      await tester.tap(find.bySemanticsLabel('Cancel edit'));
      await tester.pumpAndSettle();
      expect(find.text('Edit message'), findsNothing);
      expect(_fieldText(tester), isEmpty);
      expect(transport.startingWith('PATCH '), isEmpty);
    });

    testWidgets('the draft waits while editing and comes back after cancel '
        'and save', (tester) async {
      await _pumpChat(tester, 'c-dm-tika');
      await _send(tester, 'See you at 8');
      await tester.enterText(find.byType(TextField), 'half typed');
      await tester.pump();

      await _choose(tester, 'See you at 8', 'Edit');
      expect(_fieldText(tester), 'See you at 8');
      await tester.tap(find.bySemanticsLabel('Cancel edit'));
      await tester.pumpAndSettle();
      expect(_fieldText(tester), 'half typed');

      await _choose(tester, 'See you at 8', 'Edit');
      await tester.enterText(find.byType(TextField), 'See you at 9');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Save edit'));
      await tester.pumpAndSettle();
      expect(find.text('Edit message'), findsNothing);
      expect(find.text('See you at 9'), findsOneWidget);
      expect(_fieldText(tester), 'half typed');
    });

    testWidgets('unsent on another device: edit mode ends with the draft '
        'back', (tester) async {
      final transport = await _pumpChat(tester, 'c-dm-tika');
      await _send(tester, 'See you at 8');
      final id =
          (transport.bodiesOf('POST /chats/c-dm-tika/messages').single!
              as Map<Object?, Object?>)['id'];
      await tester.enterText(find.byType(TextField), 'half typed');
      await tester.pump();
      await _choose(tester, 'See you at 8', 'Edit');

      final container = _container(tester);
      await container.read(apiProvider).delete('/chats/c-dm-tika/messages/$id');
      container.invalidate(chatMessagesProvider('c-dm-tika'));
      await tester.pumpAndSettle();

      expect(find.text('Edit message'), findsNothing);
      expect(_fieldText(tester), 'half typed');
    });

    testWidgets('after 15 minutes the save is refused with a toast and the '
        'text stays', (tester) async {
      await _pumpChat(tester, 'c-dm-tika');
      await _send(tester, 'See you at 8');
      await _choose(tester, 'See you at 8', 'Edit');

      final later = tikumNow().add(const Duration(minutes: 16));
      debugTikumNowOverride = later;
      addTearDown(() => debugTikumNowOverride = null);
      await tester.enterText(find.byType(TextField), 'See you at 9');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Save edit'));
      await tester.pumpAndSettle();

      expect(
        find.text('You can only edit a message for 15 minutes.'),
        findsOneWidget,
      );
      expect(_fieldText(tester), 'See you at 9');
      expect(find.text('Edit message'), findsOneWidget);
    });

    testWidgets('an edited message from the sample shows Edited', (
      tester,
    ) async {
      await _pumpChat(tester, 'c-s17');
      final bubble = tester.widget<TikumChatBubble>(
        _live('Just hanging out and coffee this time.'),
      );
      expect(bubble.edited, isTrue);
      expect(find.text('Edited'), findsOneWidget);
    });
  });

  group('forward', () {
    testWidgets('a photo message has no Forward', (tester) async {
      await _pumpChat(tester, 'c-dm-raka');
      await _hold(
        tester,
        'Bibs are provided on Sunday, just bring your shoes.',
      );
      expect(find.text('Copy text'), findsOneWidget);
      expect(find.text('Forward'), findsNothing);
    });

    testWidgets('the picker lists the chats I can write in, up to 5 picks', (
      tester,
    ) async {
      await _pumpChat(tester, 'c-dm-tika');
      await _choose(tester, _tikaAsks, 'Forward');

      expect(find.text('Forward to'), findsOneWidget);
      final bar = find.widgetWithText(TikumActionBar, 'Send');
      expect(tester.widget<TikumActionBar>(bar).onPrimary, isNull);
      expect(
        find.widgetWithText(TikumActionBar, 'Pick up to 5 chats'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('forward-c-sunmori')), findsOneWidget);
      // Archived session chats are read-only.
      expect(find.byKey(const ValueKey('forward-c-s9')), findsNothing);
      expect(find.byKey(const ValueKey('forward-c-s12')), findsNothing);

      final rows = find.byType(TikumChatRow);
      expect(rows.evaluate().length, greaterThan(5));
      for (var i = 0; i < 5; i++) {
        await tester.tap(rows.at(i));
        await tester.pump();
      }
      await tester.tap(rows.at(5));
      await tester.pump();
      expect(tester.widget<TikumActionBar>(bar).onPrimary, isNotNull);
      expect(find.text('You can forward to up to 5 chats.'), findsOneWidget);
      expect(tester.widget<TikumChatRow>(rows.at(5)).checked, isFalse);
      await tester.pumpAndSettle();
    });

    testWidgets('a direct chat with someone I blocked is left out', (
      tester,
    ) async {
      final backend = fileBackedBackend();
      await backend.handle('POST', '/blocks', body: {'user_id': 'u-raka'});
      await _pumpChat(tester, 'c-dm-tika', backend: backend);
      await _choose(tester, _tikaAsks, 'Forward');

      expect(find.byKey(const ValueKey('forward-c-dm-sari')), findsOneWidget);
      expect(find.byKey(const ValueKey('forward-c-dm-raka')), findsNothing);
      // Raka is in the group, which blocks don't affect.
      expect(find.byKey(const ValueKey('forward-c-sunmori')), findsOneWidget);
    });

    testWidgets('sending to two chats posts the text twice as forwarded', (
      tester,
    ) async {
      final transport = await _pumpChat(tester, 'c-dm-tika');
      await _choose(tester, _tikaAsks, 'Forward');

      await tester.tap(find.byKey(const ValueKey('forward-c-sunmori')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('forward-c-dm-raka')));
      await tester.pump();
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();

      expect(find.text('Forwarded to 2 chats'), findsOneWidget);
      expect(find.text('Forward to'), findsNothing);
      final bodies = [
        ...transport.bodiesOf('POST /chats/c-sunmori/messages'),
        ...transport.bodiesOf('POST /chats/c-dm-raka/messages'),
      ].cast<Map<Object?, Object?>>();
      expect(bodies, hasLength(2));
      for (final body in bodies) {
        expect(body['content'], _tikaAsks);
        expect(body['is_forwarded'], isTrue);
        expect(body['id'], isNot('m-dm-tika-3'));
        expect(body.containsKey('mentions'), isFalse);
      }
      expect(bodies.first['id'], isNot(bodies.last['id']));

      // The new message carries the label in its chat.
      final api = _container(tester).read(apiProvider);
      final page = asJson(await api.get('/chats/c-sunmori/messages'));
      final sent = asJsonList(page['items'])
          .firstWhere((m) => m['content'] == _tikaAsks);
      expect(sent['is_forwarded'], isTrue);
    });

    testWidgets('a forwarded message shows Forwarded', (tester) async {
      await _pumpChat(tester, 'c-s13');
      final bubble = tester.widget<TikumChatBubble>(_live('Bibs provided'));
      expect(bubble.forwarded, isTrue);
      expect(find.text('Forwarded'), findsOneWidget);
      expect(bubble.semanticsLabel, contains('Forwarded'));
    });
  });

  group('pin', () {
    testWidgets('pinning shows the bar with the text', (tester) async {
      final transport = await _pumpChat(tester, 'c-dm-tika');
      expect(_pinnedBar, findsNothing);

      await _choose(tester, _tikaAsks, 'Pin');

      expect(find.text('Message pinned'), findsOneWidget);
      expect(transport.bodiesOf('PUT /chats/c-dm-tika/pinned-message'), [
        {'message_id': 'm-dm-tika-3'},
      ]);
      expect(_onBar(_tikaAsks), findsOneWidget);
      expect(
        find.bySemanticsLabel('Pinned message from Tika: $_tikaAsks'),
        findsOneWidget,
      );

      // Held again, it offers Unpin.
      await _hold(tester, _tikaAsks);
      expect(find.text('Unpin'), findsOneWidget);
      expect(find.text('Pin'), findsNothing);
      await _closeFocus(tester);
    });

    testWidgets('replacing the pinned message asks first, and the group '
        'gets the system line', (tester) async {
      await _pumpChat(tester, 'c-sunmori');
      expect(_onBar('Sunday 06:00 at BSD?'), findsOneWidget);

      await _choose(tester, 'Count me in!', 'Pin');
      expect(find.text('Replace the pinned message?'), findsOneWidget);
      expect(find.text('Only one message can be pinned.'), findsOneWidget);
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();

      expect(_onBar('Count me in!'), findsOneWidget);
      expect(_onBar('Sunday 06:00 at BSD?'), findsNothing);
      expect(find.text('Alvin pinned a message'), findsOneWidget);
    });

    testWidgets('tapping the bar shows the message', (tester) async {
      await _pumpChat(tester, 'c-sunmori');

      await tester.tap(_onBar('Sunday 06:00 at BSD?'));
      bool highlighted() => tester
          .widget<TikumChatBubble>(_live('Sunday 06:00 at BSD?'))
          .highlighted;
      for (var i = 0; i < 40 && !highlighted(); i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(highlighted(), isTrue);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
    });

    testWidgets('Unpin on the bar removes it', (tester) async {
      final transport = await _pumpChat(tester, 'c-sunmori');

      await tester.tap(find.bySemanticsLabel('Unpin message'));
      await tester.pumpAndSettle();

      expect(
        transport.calls,
        contains('DELETE /chats/c-sunmori/pinned-message'),
      );
      expect(find.text('Message unpinned'), findsOneWidget);
      expect(_pinnedBar, findsNothing);
    });

    testWidgets("a session chat I don't host: no Pin, Unpin or X", (
      tester,
    ) async {
      // Raka, the host, pinned his message.
      final transport = await _pumpChat(
        tester,
        'c-s11',
        rewrite: (call, answer) => call == 'GET /chats/c-s11'
            ? {
                ...asJson(answer),
                'pinned_message': {
                  'id': 'm-s11-6',
                  'sender': _person('u-raka', 'Raka Pratama'),
                  'content': 'Court 3, bring water',
                  'media_types': const <String>[],
                  'sent_at': '2025-11-14T18:00:00+07:00',
                },
              }
            : null,
      );

      expect(_onBar('Court 3, bring water'), findsOneWidget);
      expect(find.bySemanticsLabel('Unpin message'), findsNothing);
      await _hold(tester, 'Court 3, bring water');
      expect(find.text('Reply'), findsOneWidget);
      expect(find.text('Unpin'), findsNothing);
      await _closeFocus(tester);
      await _hold(tester, "I have one, I'll bring it.");
      expect(find.text('Pin'), findsNothing);
      await _closeFocus(tester);
      expect(transport.startingWith('GET /sessions/'), isEmpty);
    });

    testWidgets('a session chat I host: Pin, then the X unpins', (
      tester,
    ) async {
      final transport = await _pumpChat(tester, 'c-s1');

      await _choose(tester, 'Splendor please 🙏', 'Pin');
      expect(transport.bodiesOf('PUT /chats/c-s1/pinned-message'), [
        {'message_id': 'm-s1-2'},
      ]);
      expect(_onBar('Splendor please 🙏'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Unpin message'));
      await tester.pumpAndSettle();
      expect(transport.calls, contains('DELETE /chats/c-s1/pinned-message'));
      expect(_pinnedBar, findsNothing);
    });

    testWidgets('having blocked the other person: Unpin but no Pin', (
      tester,
    ) async {
      final backend = fileBackedBackend();
      await backend.handle(
        'PUT',
        '/chats/c-dm-raka/pinned-message',
        body: {'message_id': 'm-dm-raka-2'},
      );
      await backend.handle('POST', '/blocks', body: {'user_id': 'u-raka'});
      final transport = await _pumpChat(tester, 'c-dm-raka', backend: backend);

      await _hold(
        tester,
        'Bibs are provided on Sunday, just bring your shoes.',
      );
      expect(find.text('Pin'), findsNothing);
      await _closeFocus(tester);

      await _choose(tester, 'Nice. See you at the arena at 4!', 'Unpin');
      expect(
        transport.calls,
        contains('DELETE /chats/c-dm-raka/pinned-message'),
      );
      expect(_pinnedBar, findsNothing);
    });
  });

  group('mentions', () {
    testWidgets('"@" in a group offers the members; a pick is sent in '
        'mentions', (tester) async {
      final transport = await _pumpChat(tester, 'c-sunmori');

      await tester.enterText(find.byType(TextField), '@');
      await tester.pump();
      expect(_suggestions, findsOneWidget);
      expect(
        find.descendant(
          of: _suggestions,
          matching: find.textContaining('Alvin'),
        ),
        findsNothing,
      );

      await tester.enterText(find.byType(TextField), '@Bi');
      await tester.pump();
      final bima = find.descendant(
        of: _suggestions,
        matching: find.textContaining('Bima'),
      );
      expect(bima, findsOneWidget);
      await tester.tap(bima);
      await tester.pump();
      expect(_fieldText(tester), '@Bima ');
      expect(_suggestions, findsNothing);

      await tester.enterText(find.byType(TextField), '@Bima see you at BSD');
      await tester.pump();
      await tester.tap(_sendButton);
      await tester.pumpAndSettle();

      final body =
          transport.bodiesOf('POST /chats/c-sunmori/messages').single!
              as Map<Object?, Object?>;
      expect(body['mentions'], ['u-bima']);
    });

    testWidgets('deleting "@Name" drops the mention', (tester) async {
      final transport = await _pumpChat(tester, 'c-sunmori');

      await tester.enterText(find.byType(TextField), '@Bi');
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: _suggestions,
          matching: find.textContaining('Bima'),
        ),
      );
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'see you at BSD');
      await tester.pump();
      await tester.tap(_sendButton);
      await tester.pumpAndSettle();

      final body =
          transport.bodiesOf('POST /chats/c-sunmori/messages').single!
              as Map<Object?, Object?>;
      expect(body.containsKey('mentions'), isFalse);
    });

    testWidgets('two members with the same first name: each pick writes the '
        'full name and is sent', (tester) async {
      // Bima and Dimas, renamed to share a first name.
      const renamed = {'u-bima': 'Muhammad Bima', 'u-dimas': 'Muhammad Dimas'};
      final transport = await _pumpChat(
        tester,
        'c-sunmori',
        rewrite: (call, answer) {
          if (call != 'GET /chats/c-sunmori') return null;
          final room = asJson(answer);
          return {
            ...room,
            'members': [
              for (final m in asJsonList(room['members']))
                {
                  ...m,
                  'user': {
                    ...asJson(m['user']),
                    'name':
                        renamed[asJson(m['user'])['id']] ??
                        asJson(m['user'])['name'],
                  },
                },
            ],
          };
        },
      );

      Future<void> pick(String typed, String name) async {
        await tester.enterText(find.byType(TextField), typed);
        await tester.pump();
        await tester.tap(
          find.descendant(of: _suggestions, matching: find.text(name)),
        );
        await tester.pump();
      }

      await pick('@Muh', 'Muhammad Bima');
      expect(_fieldText(tester), '@Muhammad Bima ');
      await pick('@Muhammad Bima @Muh', 'Muhammad Dimas');
      expect(_fieldText(tester), '@Muhammad Bima @Muhammad Dimas ');
      await tester.tap(_sendButton);
      await tester.pumpAndSettle();

      final body =
          transport.bodiesOf('POST /chats/c-sunmori/messages').single!
              as Map<Object?, Object?>;
      expect(body['mentions'], unorderedEquals(['u-bima', 'u-dimas']));
    });

    testWidgets('in the bubble the longest name wins: "@Muhammad Ali" opens '
        'Ali', (tester) async {
      final opened = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: tikumTheme(),
          home: Scaffold(
            body: TikumLinkText(
              '@Muhammad Ali and @Muhammad Rizki',
              style: const TextStyle(),
              mentions: [
                TikumMention(
                  names: const ['Muhammad', 'Muhammad Rizki'],
                  onTap: () => opened.add('rizki'),
                ),
                TikumMention(
                  names: const ['Muhammad', 'Muhammad Ali'],
                  onTap: () => opened.add('ali'),
                ),
              ],
            ),
          ),
        ),
      );

      for (final name in ['@Muhammad Ali', '@Muhammad Rizki']) {
        final span = _span(tester, '@Muhammad Ali', name);
        (span.recognizer! as TapGestureRecognizer).onTap!();
      }
      expect(opened, ['ali', 'rizki']);
    });

    testWidgets('a direct chat offers no one', (tester) async {
      await _pumpChat(tester, 'c-dm-tika');
      await tester.enterText(find.byType(TextField), '@');
      await tester.pump();
      expect(_suggestions, findsNothing);
    });

    testWidgets('a mention of me is highlighted and opens the profile', (
      tester,
    ) async {
      await _pumpChat(tester, 'c-sunmori');

      final span = _span(tester, '@Alvin me too', '@Alvin');
      expect(span.style?.fontWeight, FontWeight.w600);
      (span.recognizer! as TapGestureRecognizer).onTap!();
      await tester.pumpAndSettle();
      expect(find.text('User page u-alvin'), findsOneWidget);
    });
  });

  group('session chat', () {
    testWidgets('no session card; the title opens the session; no GET '
        '/sessions/{id}', (tester) async {
      final transport = await _pumpChat(tester, 'c-s1');

      expect(_pinnedBar, findsNothing);
      expect(find.text('Kopi Ruang · 5/8 · Free'), findsNothing);
      expect(transport.startingWith('GET /sessions/'), isEmpty);

      await tester.tap(find.text('Board Game Night'));
      await tester.pumpAndSettle();
      expect(find.text('Session page s1'), findsOneWidget);
    });
  });
}
