import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/clock.dart' show debugTikumNowOverride;
import 'package:tikum/core/models/json.dart' show asItems;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/features/chats/chat_screen.dart';
import 'package:tikum/features/chats/chat_tools_screens.dart';

import 'chat_server.dart';
import 'test_app.dart';

final _field = find.descendant(
  of: find.byType(TikumComposer),
  matching: find.byType(TextField),
);

/// A phone on its side: 952x427 under a 52 px status bar.
void _landscape(WidgetTester tester) {
  tester.view
    ..physicalSize = const Size(952, 427)
    ..padding = const FakeViewPadding(top: 52, bottom: 24)
    ..viewPadding = const FakeViewPadding(top: 52, bottom: 24);
}

/// The keyboard opens, 262 px high: 165 px are left above it.
Future<void> _openKeyboard(WidgetTester tester) async {
  await tester.showKeyboard(_field);
  tester.view
    ..viewInsets = const FakeViewPadding(bottom: 262)
    ..padding = const FakeViewPadding(top: 52);
  await tester.pumpAndSettle();
}

Future<void> _closeKeyboard(WidgetTester tester) async {
  tester.view
    ..viewInsets = FakeViewPadding.zero
    ..padding = const FakeViewPadding(top: 52, bottom: 24);
  await tester.pumpAndSettle();
}

/// The sample backend, whose chat search fails while [fails].
class _FailingSearch implements ApiTransport {
  _FailingSearch(this._backend);

  final SampleBackend _backend;
  bool fails = true;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) {
    if (fails && (query?.containsKey('q') ?? false)) {
      throw const TikumApiException(500, genericErrorMessage);
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

void main() {
  // R2-4: with the keyboard up the reply bar was a sliver, so it couldn't be
  // read or cancelled while typing.
  for (final bar in ['reply', 'edit']) {
    testWidgets('in landscape the $bar bar is whole above the message box', (
      tester,
    ) async {
      final server = ChatServer(20)..write('u-alvin', 'My message');
      server.readBy('u-alvin');
      debugTikumNowOverride = DateTime.utc(2025, 11, 1, 0, 21);
      addTearDown(() => debugTikumNowOverride = null);
      await pumpServerChat(tester, server);
      await tester.pumpAndSettle();
      final text = bar == 'reply' ? 'Message 18' : 'My message';
      await tester.longPress(find.text(text));
      await tester.pumpAndSettle();
      await tester.tap(find.text(bar == 'reply' ? 'Reply' : 'Edit'));
      await tester.pumpAndSettle();
      _landscape(tester);
      await tester.pumpAndSettle();
      final closed = tester.getSize(find.byType(TikumComposer)).height;

      await _openKeyboard(tester);
      final field = tester.getRect(_field);
      expect(field.bottom, lessThanOrEqualTo(165));
      final quoted = find.bySemanticsLabel(
        RegExp('^(Replying to .+|Edit message): $text'),
      );
      final cancel = find.bySemanticsLabel('Cancel $bar');
      for (final part in [quoted, cancel]) {
        final rect = tester.getRect(part);
        expect(rect.top, greaterThanOrEqualTo(52));
        expect(rect.bottom, lessThanOrEqualTo(field.top));
      }
      expect(tester.getSize(cancel).height, greaterThanOrEqualTo(40));

      // Only while the keyboard is up.
      await _closeKeyboard(tester);
      expect(tester.getSize(find.byType(TikumComposer)).height, closed);
      await _openKeyboard(tester);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(cancel, findsNothing);
      expect(tester.widget<TextField>(_field).focusNode!.hasFocus, isTrue);
    });
  }

  testWidgets('in landscape the button to the newest message waits until it '
      'fits', (tester) async {
    await pumpServerChat(tester, ChatServer(60)..readBy('u-alvin'));
    _landscape(tester);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await tester.pumpAndSettle();
    double shown() => tester
        .widget<AnimatedOpacity>(find.byKey(TikumJumpToLatest.fadeKey))
        .opacity;
    expect(shown(), 1);
    await _openKeyboard(tester);
    expect(shown(), 0);
    await _closeKeyboard(tester);
    expect(shown(), 1);
  });

  for (final scale in [1.0, 2.0, 2.6]) {
    /// Search in a chat for "zzzz", in what the keyboard leaves of the page.
    Future<void> search(WidgetTester tester, TikumApi api) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      _landscape(tester);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpWidget(
        ProviderScope(
          retry: tikumRetry,
          overrides: [apiProvider.overrideWithValue(api)],
          child: MaterialApp(
            theme: tikumTheme(),
            home: const ChatSearchScreen(chatId: 'c-dm-tika'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      tester.view
        ..viewInsets = const FakeViewPadding(bottom: 262)
        ..padding = const FakeViewPadding(top: 52);
      await tester.enterText(find.byType(TextField), 'zzzz');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle(); // an overflow fails the test
    }

    /// [finder] shows between the search field and the keyboard: whole at
    /// text size 1.0, and filling most of the strip above that.
    void expectSeen(WidgetTester tester, Finder finder) {
      final rect = tester.getRect(finder);
      final top = tester.getRect(find.byType(TikumSearchField)).bottom;
      final strip = Rect.fromLTRB(0, top, 952, 165);
      final seen = rect.intersect(strip);
      expect(
        seen.height,
        greaterThanOrEqualTo(math.min(rect.height, strip.height) * 0.75),
      );
      if (scale == 1) expect(seen, rect);
    }

    testWidgets('in landscape chat search says that nothing matches, text '
        'size $scale', (tester) async {
      await search(tester, fileBackedApi());
      expectSeen(tester, find.text('No messages found'));
    });

    testWidgets('in landscape a failed chat search can be tried again, text '
        'size $scale', (tester) async {
      final backend = fileBackedBackend();
      final transport = _FailingSearch(backend);
      await search(tester, TikumApi(backend: backend, live: transport));
      expectSeen(tester, find.text(genericErrorMessage));
      final retry = find.text('Try again');
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      transport.fails = false;
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expectSeen(tester, find.text('No messages found'));
    });
  }

  for (final reply in [false, true]) {
    testWidgets('a phone in landscape shows the message box'
        '${reply ? ', with a reply' : ' and the newest message'} above the '
        'keyboard', (tester) async {
      final server = ChatServer(20)..readBy('u-alvin');
      await pumpServerChat(tester, server);
      await tester.pumpAndSettle();
      if (reply) {
        await tester.longPress(find.text('Message 18'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Reply'));
        await tester.pumpAndSettle();
      }
      _landscape(tester);
      await tester.pumpAndSettle();
      expect(find.byType(TikumChatHeader), findsOneWidget);
      final edited = find.descendant(
        of: _field,
        matching: find.byType(EditableText),
      );
      final editor = tester.state(edited);

      await _openKeyboard(tester); // an overflow fails the test
      await tester.enterText(_field, 'On my way');
      await tester.pumpAndSettle();
      final field = tester.getRect(_field);
      expect(field.top, greaterThanOrEqualTo(52));
      expect(field.bottom, lessThanOrEqualTo(165));
      if (!reply) {
        final newest = tester.getRect(find.text('Message 19'));
        expect(newest.top, greaterThanOrEqualTo(52));
        expect(newest.bottom, lessThanOrEqualTo(field.top));
      }
      expect(find.byType(TikumChatHeader), findsNothing);
      final focus = tester.widget<TextField>(_field).focusNode!;
      expect(focus.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(tester.state(edited), same(editor));

      await _closeKeyboard(tester);
      expect(find.byType(TikumChatHeader), findsOneWidget);
      expect(find.text('On my way'), findsOneWidget);
    });
  }

  testWidgets('the archived notice scrolls in landscape with large text', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    _landscape(tester);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final api = fileBackedApi();
    final archived = asItems(
      await api.get('/chats', query: {'filter': 'archived'}),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(api)],
        child: MaterialApp(
          theme: tikumTheme(),
          home: ChatScreen(chatId: archived.first['id']! as String),
        ),
      ),
    );
    await tester.pumpAndSettle(); // an overflow fails the test
    expect(find.byType(TikumNotice), findsOneWidget);
    expect(tester.getRect(find.byType(TikumComposer)).bottom, 427);
  });
}
