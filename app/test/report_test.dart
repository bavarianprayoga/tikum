import 'dart:io';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/features/users/report_sheet.dart';
import 'package:tikum/main.dart';

import 'test_app.dart';

/// Records the requests on live routes and answers them from the sample
/// backend; with [refuseReports] set, POST /reports throws it.
class _RecordingTransport implements ApiTransport {
  _RecordingTransport(this._backend, {this.refuseReports});

  final SampleBackend _backend;
  final TikumApiException? refuseReports;
  final calls = <(String, String, Object?)>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    calls.add((method, path, body));
    if (refuseReports != null && method == 'POST' && path == '/reports') {
      throw refuseReports!;
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// Takes reports and refuses blocks.
class _RefusedBlock implements ApiTransport {
  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (path == '/blocks') throw const TikumApiException(500, 'Failed');
    return const <String, Object?>{};
  }
}

/// Opens a profile (Raka's) and the report sheet, with requests recorded.
Future<_RecordingTransport> _openReport(
  WidgetTester tester, {
  String userId = 'u-raka',
  String name = 'Raka',
  TikumApiException? refuseReports,
}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  final transport = _RecordingTransport(backend, refuseReports: refuseReports);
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
      ],
      child: const TikumApp(),
    ),
  );
  await tester.pumpAndSettle();
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/user/$userId');
  await tester.pumpAndSettle();
  await tester.tap(find.bySemanticsLabel('More options'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Report $name'));
  await tester.pumpAndSettle();
  return transport;
}

void main() {
  testWidgets('report actions fit at 360 dp and stay above the keyboard', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final bytes = File('assets/fonts/PlusJakartaSans-Medium.ttf')
          .readAsBytes()
          .then((b) => b.buffer.asByteData());
      await (FontLoader('Plus Jakarta Sans')..addFont(bytes)).load();
    });
    await _openReport(tester);
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.viewInsets = const FakeViewPadding(bottom: 780);
    await tester.pumpAndSettle();

    final bar = find.byType(TikumActionBar);
    final cancel = find.descendant(of: bar, matching: find.text('Cancel'));
    final submit = find.descendant(of: bar, matching: find.text('Send report'));
    for (final label in [cancel, submit]) {
      final text = tester.renderObject<RenderParagraph>(
        find.descendant(of: label, matching: find.byType(RichText)),
      );
      expect(text.didExceedMaxLines, isFalse);
    }
    final position = tester.getCenter(submit);
    expect(tester.getCenter(cancel).dy, position.dy);
    expect(tester.getCenter(cancel).dx, lessThan(position.dx));
    expect(tester.getBottomLeft(bar).dy, closeTo(380, 0.1));
    await tester.drag(find.text('Report Raka').last, const Offset(0, -250));
    await tester.pumpAndSettle();
    expect(tester.getCenter(submit), position);
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.byType(ReportSheet), findsNothing);
  });

  testWidgets("reporting someone I blocked doesn't offer to block them", (
    tester,
  ) async {
    await _openReport(tester, userId: 'u-dian', name: 'dian_88');
    expect(find.text('Report dian_88'), findsOneWidget);
    expect(find.textContaining('Also block'), findsNothing);
  });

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
      await tester.tap(find.text('Send report'));
      await tester.pumpAndSettle();

      final report = transport.calls.singleWhere(
        (c) => c.$1 == 'POST' && c.$2 == '/reports',
      );
      expect(report.$3, {'user_id': 'u-raka', 'reason': reason});
      expect(find.text(reportSentMessage), findsOneWidget);
    });
  }

  // The block's error alone read as if the report had failed too.
  test(
    'a failed block after a message report says the report went through',
    () async {
      final container = ProviderContainer(
        overrides: [
          apiProvider.overrideWithValue(TikumApi(live: _RefusedBlock())),
        ],
      );
      addTearDown(container.dispose);
      await expectLater(
        container
            .read(socialActionsProvider)
            .report(
              reason: 'spam_or_scam',
              messageId: 'm1',
              alsoBlock: true,
              blockUserId: 'u-raka',
            ),
        throwsA(
          isA<TikumApiException>().having(
            (e) => e.message,
            'message',
            blockAfterReportFailedMessage,
          ),
        ),
      );
    },
  );

  testWidgets('a refused report shows the error in the sheet', (tester) async {
    await _openReport(
      tester,
      refuseReports: const TikumApiException(
        400,
        'Some details need fixing.',
        code: 'VALIDATION_FAILED',
      ),
    );
    await tester.tap(find.text('Something else'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send report'));
    await tester.pumpAndSettle();

    final sheet = find.byType(ReportSheet);
    expect(sheet, findsOneWidget);
    expect(
      find.descendant(
        of: sheet,
        matching: find.text('Some details need fixing.'),
      ),
      findsOneWidget,
    );
    expect(find.text(reportSentMessage), findsNothing);
    // The page's toast would be painted under the sheet.
    expect(find.byType(SnackBar), findsNothing);
  });
}
