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
/// wait for [hold] when it's set, as a profile does for [holdProfile], which
/// fails as without a connection while [profileDown].
/// [relationship] is what a search says about everyone it finds, when set.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  final searches = <String?>[];
  Completer<void>? hold;
  Completer<void>? holdProfile;
  bool profileDown = false;
  String? relationship;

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
    if (method == 'GET' && path.startsWith('/users/u-')) {
      await holdProfile?.future;
      if (profileDown) throw const TikumApiException(0, connectionErrorMessage);
    }
    final json = await _backend.handle(method, path, query: query, body: body);
    if (path != '/users' || relationship == null) return json;
    return {
      ...json! as Map<String, Object?>,
      'items': [
        for (final item in (json as Map)['items'] as List)
          {
            ...item as Map<String, Object?>,
            'relationship': relationship,
            'friendship_id': relationship == 'none' ? null : 'f-test',
          },
      ],
    };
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

/// Leaves the app and comes back.
Future<void> _toForeground(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pumpAndSettle();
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
    expect(find.text('Add friend'), findsNothing);
    expect(find.text('Friends'), findsOneWidget);
    transport.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Friends'), findsOneWidget);
  });

  // The same button as on a profile, so it asks here too.
  testWidgets('Friends in the search asks before it unfriends', (tester) async {
    await _open(tester, '/friends/add');
    await tester.enterText(find.byType(EditableText), 'raka');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Friends'));
    await tester.pumpAndSettle();
    expect(find.text('Unfriend Raka?'), findsOneWidget);
    await tester.tap(find.text('Unfriend'));
    await tester.pumpAndSettle();
    expect(find.text('Add friend'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  // The search loads again before the profile opened from it does.
  testWidgets('Add in the search shows on the profile until that has loaded '
      'again', (tester) async {
    final transport = await _open(tester, '/friends/add');
    await tester.enterText(find.byType(EditableText), 'hana');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hana'));
    await tester.pumpAndSettle();
    expect(find.text('Add friend'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    transport.holdProfile = Completer();
    await tester.tap(find.text('Add friend'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hana'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Requested'), findsOneWidget);
    expect(find.text('Add friend'), findsNothing);

    transport.holdProfile!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Requested'), findsOneWidget);
  });

  // They declined on their own phone: no push says so.
  testWidgets('a search shows a declined request as Add again back in the '
      'app', (tester) async {
    final transport = await _open(tester, '/friends/add');
    transport.relationship = 'request_sent';
    await tester.enterText(find.byType(EditableText), 'hana');
    await tester.pumpAndSettle();
    expect(find.text('Requested'), findsOneWidget);

    transport.relationship = 'none';
    await _toForeground(tester);
    expect(find.text('Requested'), findsNothing);
    expect(find.text('Add friend'), findsOneWidget);
  });

  // The search and the lists above it load apart.
  testWidgets('a person I add on Friends moves to Sent requests, never shown '
      'twice', (tester) async {
    final transport = await _open(tester, '/friends');
    await tester.enterText(find.byType(EditableText), 'hana');
    await tester.pumpAndSettle();
    transport.hold = Completer();
    await tester.tap(find.text('Add friend'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Sent requests'), findsOneWidget);
    expect(find.text('Hana'), findsOneWidget);
    transport.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Hana'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  // The button ignores taps until the profile has loaded again.
  testWidgets('Add friend works again after the profile failed to load', (
    tester,
  ) async {
    final transport = await _open(tester, '/friends/add');
    await tester.enterText(find.byType(EditableText), 'hana');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hana'));
    await tester.pumpAndSettle();

    transport.profileDown = true;
    await tester.tap(find.text('Add friend'));
    await tester.pumpAndSettle();
    // Past the automatic retries (tikumRetry).
    await tester.pump(const Duration(seconds: 6));
    transport.profileDown = false;
    await _toForeground(tester);

    await tester.tap(find.text('Requested'));
    await tester.pumpAndSettle();
    expect(find.text('Cancel request'), findsOneWidget);
  });

  // The search still says they asked me.
  testWidgets('a person I accept on Friends moves to All friends, never shown '
      'twice', (tester) async {
    final transport = await _open(tester, '/friends');
    await tester.enterText(find.byType(EditableText), 'nadia');
    await tester.pumpAndSettle();
    transport.hold = Completer();
    await tester.tap(find.text('Accept'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 600));
    }
    expect(find.text('Friend requests'), findsNothing);
    expect(find.text('Nadia'), findsOneWidget);
    expect(find.text('Accept'), findsNothing);
    transport.hold!.complete();
    await tester.pump(const Duration(seconds: 6));
  });
}
