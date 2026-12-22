import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/motion_widgets.dart';
import 'package:tikum/features/chats/chat_screen.dart';

import '../test_app.dart';

// ------------------------------------------------------------ tray

const _photo = TikumMediaItem(
  imagePath: 'assets/images/sessions/board-game-night.jpg',
);

Future<void> _pumpComposer(
  WidgetTester tester, {
  required int count,
  bool reduced = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: tikumTheme(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: Scaffold(
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Expanded(child: SizedBox()),
                TikumComposer(
                  onSend: () {},
                  onAttach: () {},
                  onRemove: (_) {},
                  attachments: [for (var i = 0; i < count; i++) _photo],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

double _composerHeight(WidgetTester tester) =>
    tester.getSize(find.byType(TikumComposer)).height;

Finder get _thumbs => find.descendant(
  of: find.byType(TikumComposer),
  matching: find.byType(TikumStaggeredFadeIn),
);

/// The rendered opacity of the [i]th tray thumb's fade.
double _thumbOpacity(WidgetTester tester, int i) => tester
    .widget<Opacity>(
      find.descendant(of: _thumbs.at(i), matching: find.byType(Opacity)).first,
    )
    .opacity;

// ------------------------------------------------------------ unsend

/// Answers every request from the sample backend.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    return _backend.handle(method, path, query: query, body: body);
  }
}

Future<void> _pumpChat(WidgetTester tester, {bool reduced = false}) async {
  final backend = fileBackedBackend();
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
          TikumApi(backend: backend, live: _Transport(backend)),
        ),
      ],
      child: MaterialApp.router(
        theme: tikumTheme(),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

const _text = 'Running five minutes late';

Finder get _bubble => find.descendant(
  of: find.byType(TikumChatBubble, skipOffstage: false),
  matching: find.text(_text, skipOffstage: false),
);

/// Sends [_text] and chooses "Unsend for everyone" in its focus view, then
/// waits for the view to close (the unsend starts once it has).
Future<void> _sendThenUnsend(WidgetTester tester) async {
  await tester.enterText(
    find.descendant(
      of: find.byType(TikumComposer),
      matching: find.byType(TextField),
    ),
    _text,
  );
  await tester.pump();
  await tester.tap(
    find.byWidgetPredicate((w) => w is TikumIcon && w.icon == TikumIcons.send),
  );
  await tester.pumpAndSettle();
  expect(_bubble, findsOneWidget);

  await tester.longPress(_bubble);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Unsend for everyone'));
  await tester.pump();
  for (
    var i = 0;
    i < 30 && find.byType(TikumMessageFocus).evaluate().isNotEmpty;
    i++
  ) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(find.byType(TikumMessageFocus), findsNothing);
}

void main() {
  testWidgets('reduced motion: tray and fold are instant', (tester) async {
    await _pumpComposer(tester, count: 0, reduced: true);
    await _pumpComposer(tester, count: 2, reduced: true);
    await tester.pump();
    final open = _composerHeight(tester);
    expect(_thumbOpacity(tester, 0), 1);
    expect(_thumbOpacity(tester, 1), 1);
    await tester.pumpAndSettle();
    expect(_composerHeight(tester), open);

    await _pumpChat(tester, reduced: true);
    await _sendThenUnsend(tester);
    await tester.pump();
    await tester.pump();
    expect(_bubble, findsNothing);

    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Undo'));
    // Undo reveals the bubble when the toast has closed (bug fix B1).
    await tester.pumpAndSettle();
    expect(_bubble, findsOneWidget);
  });
}
