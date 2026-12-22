import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/features/users/edit_profile_screen.dart';
import 'package:tikum/features/users/other_profile_screen.dart';

import '../test_app.dart';

/// The sample backend, which refuses to block anyone while [refuses].
class _Transport implements ApiTransport {
  _Transport(this._backend, {this.refuses = false});

  final SampleBackend _backend;
  final bool refuses;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (refuses && method == 'POST' && path.contains('block')) {
      throw const TikumApiException(500, 'Not now');
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

Future<void> _open(
  WidgetTester tester,
  String location, {
  bool refuses = false,
}) async {
  final backend = fileBackedBackend();
  await pumpTikumApp(
    tester,
    api: TikumApi(
      backend: backend,
      live: _Transport(backend, refuses: refuses),
    ),
  );
  final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
  router.push(location);
  await tester.pumpAndSettle();
}

/// Expects [message] to show once, after [page] has left.
Future<void> _showsAfter(WidgetTester tester, Type page, String message) async {
  final shown = <bool>[];
  for (var i = 0; i < 90; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    final now = find.text(message).evaluate().isNotEmpty;
    if (now) expect(find.byType(page), findsNothing);
    if (shown.isEmpty || shown.last != now) shown.add(now);
  }
  expect(shown, [false, true]);
  await tester.pumpAndSettle();
}

Future<void> _block(WidgetTester tester) async {
  final block = find.text('Block Raka');
  await tester.scrollUntilVisible(
    block,
    200,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.pumpAndSettle();
  await tester.tap(block);
  await tester.pumpAndSettle();
  await tester.tap(
    find.descendant(of: find.byType(TikumDialog), matching: find.text('Block')),
  );
}

// They showed on the page that was leaving, went with it and came back.
void main() {
  testWidgets('Profile saved shows once Edit profile has left', (tester) async {
    await _open(tester, '/profile/edit');
    await tester.enterText(find.byType(EditableText).first, 'Renamed');
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Save').last);
    await _showsAfter(tester, EditProfileScreen, 'Profile saved');
  });

  testWidgets('a block shows once the profile has left', (tester) async {
    await _open(tester, '/user/u-raka');
    await _block(tester);
    await _showsAfter(tester, OtherProfileScreen, 'Raka blocked');
  });

  testWidgets('a block that failed is told on the profile', (tester) async {
    await _open(tester, '/user/u-raka', refuses: true);
    await _block(tester);
    await tester.pumpAndSettle();
    expect(find.byType(OtherProfileScreen), findsOneWidget);
    expect(find.text('Not now'), findsOneWidget);
  });
}
