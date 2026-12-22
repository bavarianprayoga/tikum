import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/models/json.dart' show asItems;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/features/chats/chat_screen.dart';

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

void main() {
  for (final reply in [false, true]) {
    testWidgets('a phone in landscape shows the message box and the newest '
        'message above the keyboard${reply ? ', with a reply' : ''}', (
      tester,
    ) async {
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
      final newest = tester.getRect(find.text('Message 19'));
      expect(newest.top, greaterThanOrEqualTo(52));
      expect(newest.bottom, lessThanOrEqualTo(field.top));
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
