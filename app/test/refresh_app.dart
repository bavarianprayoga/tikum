import 'dart:async' show Completer;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/widgets/pull_to_refresh.dart';
import 'package:tikum/core/api/push.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/bars.dart' show TikumTabBar;
import 'package:tikum/main.dart';

import 'test_app.dart';

/// Records the requests on live routes and answers them from the sample
/// backend.
class RecordingTransport implements ApiTransport {
  RecordingTransport(this.backend);

  final SampleBackend backend;
  final paths = <String>[];

  /// The path of each POST, which [answerPosts] holds back when set.
  final posts = <String>[];
  Completer<void>? answerPosts;

  /// The `status` of each GET /friends: null (friends), `incoming` or
  /// `outgoing`.
  final friendStatuses = <String?>[];

  /// The `filter` of each GET /chats: `active`, `requests` or `archived`.
  final chatFilters = <String?>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'GET') {
      paths.add(path);
      if (path == '/friends') friendStatuses.add(query?['status']);
      if (path == '/chats') chatFilters.add(query?['filter']);
    }
    if (method == 'POST') {
      posts.add(path);
      await answerPosts?.future;
    }
    return backend.handle(method, path, query: query, body: body);
  }

  /// How often each friend list has loaded: friends, requests to me,
  /// requests I sent.
  (int, int, int) get friendLoads => (
    friendStatuses.where((s) => s == null).length,
    friendStatuses.where((s) => s == 'incoming').length,
    friendStatuses.where((s) => s == 'outgoing').length,
  );
}

/// Hands the test the `show` callback main.dart passes to
/// [PushService.start].
class FakePush implements PushService {
  late void Function(PushMessage message) show;

  @override
  Future<void> start({
    required void Function(String location) open,
    required void Function(PushMessage message) show,
  }) async => this.show = show;

  @override
  Future<void> stop() async {}

  @override
  Future<String?> tokenToKeep() async => null;

  @override
  Future<bool> notificationsAllowed() async => true;

  @override
  Future<bool> askPermissionInOnboarding({required bool ask}) async => ask;
}

Future<RecordingTransport> pumpHome(
  WidgetTester tester, {
  PushService? push,
}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  final transport = RecordingTransport(backend);
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: transport),
        ),
        authProvider.overrideWith(
          () => AuthNotifier(const Ready(sampleUserId)),
        ),
        fixedLocation(),
        if (push != null) pushServiceProvider.overrideWithValue(push),
      ],
      child: const TikumApp(),
    ),
  );
  await tester.pumpAndSettle();
  return transport;
}

int homeLoads(RecordingTransport t) =>
    t.paths.where((p) => p == '/home').length;

int loads(RecordingTransport t, String path) =>
    t.paths.where((p) => p == path).length;

int chatLoads(RecordingTransport t, String filter) =>
    t.chatFilters.where((f) => f == filter).length;

Future<void> openTab(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(of: find.byType(TikumTabBar), matching: find.text(label)),
  );
  await tester.pumpAndSettle();
}

int searches(RecordingTransport t) =>
    t.paths.where((p) => p == '/sessions').length;

Future<void> openDiscover(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byType(TikumTabBar),
      matching: find.text('Discover'),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> pullDown(WidgetTester tester) async {
  await tester.fling(
    find.byType(TikumPullToRefresh),
    const Offset(0, 500),
    1000,
  );
  await tester.pumpAndSettle();
}

void resume(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}
