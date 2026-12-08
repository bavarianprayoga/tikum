import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/users/report_sheet.dart';
import 'package:tikum/main.dart';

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

/// Opens Raka's profile and the report sheet, with requests recorded.
Future<_RecordingTransport> _openReport(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  final transport = _RecordingTransport(backend);
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: transport),
        ),
        authProvider.overrideWith(
          () => AuthNotifier(const AuthState(signedIn: true)),
        ),
        fixedLocation(),
      ],
      child: const TikumApp(),
    ),
  );
  await tester.pumpAndSettle();
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/user/u-raka');
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Report Raka'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Report Raka'));
  await tester.pumpAndSettle();
  return transport;
}

void main() {
  // social.md § POST /reports: each label has its own code, which the
  // sample backend checks as the API does.
  for (final (label, reason) in [
    ("Didn't show up or cancelled last minute", 'no_show'),
    ('Asked for more than the listed fee', 'asked_for_more_than_listed_fee'),
    ('Something else', 'something_else'),
  ]) {
    testWidgets('reporting a person for "$label" sends $reason', (
      tester,
    ) async {
      final transport = await _openReport(tester);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Submit report'));
      await tester.pumpAndSettle();

      final report = transport.calls.singleWhere(
        (c) => c.$1 == 'POST' && c.$2 == '/reports',
      );
      expect(report.$3, {'user_id': 'u-raka', 'reason': reason});
      expect(find.text(reportSentMessage), findsOneWidget);
    });
  }
}
