import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/media_uploader.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart'
    show ApiIssue, ApiTransport, TikumApiException;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/inputs.dart' show TikumTextField;
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/sessions/create_session_screen.dart';
import 'package:tikum/features/sessions/create_widgets.dart';
import 'package:tikum/main.dart';

import 'test_app.dart';

/// Answers from the sample backend and records the POST /sessions bodies.
/// With [refuse] it refuses them with a `400 VALIDATION_FAILED` on that
/// field (conventions.md § Errors).
class _Transport implements ApiTransport {
  _Transport(this._backend, {this.refuse});

  final SampleBackend _backend;
  final String? refuse;
  final posts = <Object?>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) {
    if (method == 'POST' && path == '/sessions') {
      posts.add(body);
      if (refuse case final field?) {
        throw TikumApiException(
          400,
          'Some details need fixing.',
          code: 'VALIDATION_FAILED',
          issues: [
            ApiIssue(path: [field], code: 'too_big'),
          ],
        );
      }
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// Picks a photo, but loses the connection while it uploads.
class _OfflineUploader implements MediaUploader {
  @override
  Future<PickedImage?> pickImage() async => PickedImage(
    File('assets/images/sessions/board-game-night.jpg').readAsBytesSync(),
    'image/jpeg',
  );

  @override
  Future<String> upload(
    PickedMedia media, {
    required String purpose,
    Map<String, String> fields = const {},
  }) async => throw const SocketException('Connection reset by peer');

  @override
  Future<PickedImage?> fetchImage(String url) => pickImage();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Opens [location] signed in, answered by [transport], with device photos
/// from [uploader].
Future<void> _open(
  WidgetTester tester,
  String location,
  _Transport Function(SampleBackend backend) transport, {
  MediaUploader? uploader,
}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: transport(backend)),
        ),
        authProvider.overrideWith(
          () => AuthNotifier(const AuthState(signedIn: true)),
        ),
        fixedLocation(),
        if (uploader != null) mediaUploaderProvider.overrideWithValue(uploader),
      ],
      child: const TikumApp(),
    ),
  );
  await tester.pumpAndSettle();
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go(location);
  await tester.pumpAndSettle();
}

/// Types [text] into the form's field labelled [label].
Future<void> _type(WidgetTester tester, String label, String text) async {
  final field = find.descendant(
    of: find.widgetWithText(TikumTextField, label),
    matching: find.byType(TextField),
  );
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  await tester.pumpAndSettle();
}

/// Close, then Save as draft in "Leave without creating?".
Future<void> _saveDraft(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel('Close'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Save as draft'));
  await tester.pump();
}

void main() {
  // architecture.md § API client: VALIDATION_FAILED maps issues[].path to
  // form fields.
  testWidgets('an API issue on address shows under the Location field', (
    tester,
  ) async {
    // Host again of s1 fills every field the form checks.
    await _open(
      tester,
      '/create/new?hostAgain=s1',
      (backend) => _Transport(backend, refuse: 'address'),
    );

    await tester.tap(find.text('Create session').last);
    await tester.pumpAndSettle();

    final location = find.widgetWithText(SessionPickerField, 'Location');
    expect(location, findsOneWidget);
    expect(
      find.descendant(of: location, matching: find.text(apiFieldError)),
      findsOneWidget,
    );
  });

  // It showed on Create as that left, went with it and came back.
  for (final from in ['hostAgain=s1', 'draft=d-futsal-night']) {
    testWidgets('a cover that failed is told once, after Create has left: '
        '$from', (tester) async {
      await _open(
        tester,
        '/create/new',
        _Transport.new,
        uploader: _OfflineUploader(),
      );
      final page = tester.element(find.byType(CreateSessionScreen));
      await ProviderScope.containerOf(page)
          .read(apiProvider)
          .patch(
            '/sessions/d-futsal-night',
            body: {
              'place_name': 'GOR Bintaro',
              'address': 'Jl. 1',
              'area_id': 1,
            },
          );
      GoRouter.of(page).go('/create/new?$from');
      await tester.pumpAndSettle();
      if (from.startsWith('draft')) {
        await tester.tap(find.text('Add a cover photo'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Choose a photo'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Create session').last);

      final toast = find.textContaining(
        "Saved, but we couldn't add the cover photo.",
      );
      final shown = <bool>[];
      for (var i = 0; i < 120; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final now = toast.evaluate().isNotEmpty;
        if (now) expect(find.byType(CreateSessionScreen), findsNothing);
        if (shown.isEmpty || shown.last != now) shown.add(now);
      }
      expect(shown, [false, true]);
      await tester.pumpAndSettle();
    });
  }

  // app-structure.md § Drafts: the API checks a draft's lengths and numbers
  // too, so Save as draft checks them first and stays on the form.
  group('Save as draft', () {
    testWidgets('marks a minimum over the maximum and saves nothing', (
      tester,
    ) async {
      late _Transport transport;
      await _open(
        tester,
        '/create/new',
        (backend) => transport = _Transport(backend),
      );
      await _type(tester, 'Min people', '10');
      await _type(tester, 'Max people', '5');

      await _saveDraft(tester);
      await tester.pumpAndSettle();

      expect(transport.posts, isEmpty);
      expect(find.text('Leave without creating?'), findsNothing);
      expect(
        find.text("The minimum can't be more than the maximum."),
        findsOneWidget,
      );
      expect(find.text('Check what you entered and try again'), findsOneWidget);
    });

    testWidgets('may leave the required fields empty', (tester) async {
      late _Transport transport;
      await _open(
        tester,
        '/create/new',
        (backend) => transport = _Transport(backend),
      );
      await _type(tester, 'Min people', '3');

      await _saveDraft(tester);
      await tester.pumpAndSettle();

      expect(transport.posts, hasLength(1));
      expect(find.text('Session name'), findsNothing); // left Create
    });

    // Finding 2: the error escaped, so the page stayed busy and neither
    // Close nor Back did anything.
    testWidgets('leaves and says the cover is missing when its upload loses '
        'the connection', (tester) async {
      late _Transport transport;
      await _open(
        tester,
        '/create/new',
        (backend) => transport = _Transport(backend),
        uploader: _OfflineUploader(),
      );
      await tester.tap(find.text('Add a cover photo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a photo'));
      await tester.pumpAndSettle();

      await _saveDraft(tester);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(transport.posts, hasLength(1));
      expect(find.byType(CreateSessionScreen), findsNothing);
      expect(
        find.textContaining("Saved, but we couldn't add the cover photo."),
        findsOneWidget,
      );
    });

    testWidgets('marks the field of an API refusal', (tester) async {
      await _open(
        tester,
        '/create/new',
        (backend) => _Transport(backend, refuse: 'name'),
      );
      await _type(tester, 'Session name', 'Badminton Doubles');

      await _saveDraft(tester);
      await tester.pumpAndSettle();

      final name = find.widgetWithText(TikumTextField, 'Session name');
      expect(name, findsOneWidget);
      expect(
        find.descendant(of: name, matching: find.text(apiFieldError)),
        findsOneWidget,
      );
    });
  });
}
