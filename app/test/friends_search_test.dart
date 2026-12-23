import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/skeleton.dart' show TikumRowsSkeleton;

import 'test_app.dart';

/// Answers from the sample backend and records the people searches, which
/// wait for [hold] when it's set.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  final searches = <String?>[];
  Completer<void>? hold;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'GET' && path == '/users') {
      searches.add(query?['q']);
      await hold?.future;
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

Future<_Transport> _open(WidgetTester tester, String location) async {
  final backend = fileBackedBackend();
  final transport = _Transport(backend);
  await pumpTikumApp(
    tester,
    api: TikumApi(backend: backend, live: transport),
  );
  unawaited(
    GoRouter.of(tester.element(find.byType(Scaffold).first)).push(location),
  );
  await tester.pumpAndSettle();
  return transport;
}

void main() {
  // Every letter sent a request and swapped the people for the skeleton.
  testWidgets('Friends searches people once typing pauses, over the results '
      'before', (tester) async {
    final transport = await _open(tester, '/friends');
    final field = find.byType(EditableText);
    for (final text in ['h', 'ha', 'han']) {
      await tester.enterText(field, text);
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(transport.searches, isEmpty);
    await tester.pumpAndSettle();
    expect(transport.searches, ['han']);
    expect(find.text('Hana'), findsOneWidget);

    transport.hold = Completer();
    await tester.enterText(field, 'hana');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(transport.searches, ['han', 'hana']);
    expect(find.text('Hana'), findsOneWidget);
    expect(find.byType(TikumRowsSkeleton), findsNothing);
    transport.hold!.complete();
    await tester.pumpAndSettle();
  });

  // The request is gone from the lists before the search says is_friend.
  testWidgets('Accept in the search never turns back into Add', (tester) async {
    final transport = await _open(tester, '/friends/add');
    await tester.enterText(find.byType(EditableText), 'nadia');
    await tester.pumpAndSettle();
    transport.hold = Completer();
    await tester.tap(find.text('Accept'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Add'), findsNothing);
    expect(find.text('Friends'), findsOneWidget);
    transport.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Friends'), findsOneWidget);
  });
}
