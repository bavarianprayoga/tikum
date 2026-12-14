import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/features/chats/chat_screen.dart';
import 'package:tikum/features/chats/media_viewer_screen.dart';
import 'package:tikum/features/users/report_sheet.dart';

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

void main() {
  testWidgets('reporting a message with Also block blocks its sender', (
    tester,
  ) async {
    final backend = fileBackedBackend();
    final transport = _RecordingTransport(backend);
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
        ],
        child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    // m-s1-6 "See you at 7!" from Nadia (u-nadia), the newest: the chat
    // opens at its unread messages, so scroll down to it.
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('See you at 7!'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('See you at 7!'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Report message'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Spam or scam'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Also block Nadia'));
    await tester.pumpAndSettle();
    transport.calls.clear();
    // The sheet scrolls; the test's 800x600 screen doesn't show it all.
    await tester.ensureVisible(find.text('Submit report'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit report'));
    await tester.pumpAndSettle();

    final report = transport.calls.indexWhere(
      (c) => c.$1 == 'POST' && c.$2 == '/reports',
    );
    final block = transport.calls.indexWhere(
      (c) => c.$1 == 'POST' && c.$2 == '/blocks',
    );
    expect(report, isNonNegative);
    expect(block, greaterThan(report));
    expect(transport.calls[block].$3, {'user_id': 'u-nadia'});
  });

  /// Opens the viewer on [messageId]'s photo with requests recorded.
  Future<_RecordingTransport> openViewer(
    WidgetTester tester, {
    required String chatId,
    required String messageId,
  }) async {
    final backend = fileBackedBackend();
    final transport = _RecordingTransport(backend);
    final router = GoRouter(
      initialLocation: '/media',
      routes: [
        GoRoute(
          path: '/media',
          builder: (context, state) =>
              MediaViewerScreen(chatId: chatId, messageId: messageId),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiProvider.overrideWithValue(
            TikumApi(backend: backend, live: transport),
          ),
        ],
        child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('More options'));
    await tester.pumpAndSettle();
    return transport;
  }

  testWidgets("Report in the media viewer reports the photo's message", (
    tester,
  ) async {
    // m-dm-raka-1: Raka's message with one photo.
    final transport = await openViewer(
      tester,
      chatId: 'c-dm-raka',
      messageId: 'm-dm-raka-1',
    );
    await tester.tap(find.text('Report'));
    await tester.pumpAndSettle();
    expect(find.text('Report message'), findsOneWidget);
    await tester.tap(find.text('Spam or scam'));
    await tester.pumpAndSettle();
    transport.calls.clear();
    // The sheet scrolls; the test's 800x600 screen doesn't show it all.
    await tester.ensureVisible(find.text('Submit report'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit report'));
    await tester.pumpAndSettle();

    final report = transport.calls.singleWhere(
      (c) => c.$1 == 'POST' && c.$2 == '/reports',
    );
    expect(report.$3, {'message_id': 'm-dm-raka-1', 'reason': 'spam_or_scam'});
    expect(find.text(reportSentMessage), findsOneWidget);
  });

  testWidgets('the media viewer has no Report on your own photo', (
    tester,
  ) async {
    // m-s1-5: your message with one photo.
    await openViewer(tester, chatId: 'c-s1', messageId: 'm-s1-5');
    expect(find.text('Save or share'), findsOneWidget);
    expect(find.text('Report'), findsNothing);
  });
}
