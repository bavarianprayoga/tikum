import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/media_uploader.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart'
    show ApiIssue, ApiTransport, TikumApiException;
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/inputs.dart' show TikumTextField;
import 'package:tikum/core/widgets/skeleton.dart' show TikumSessionSkeleton;
import 'package:tikum/features/sessions/create_session_screen.dart';
import 'package:tikum/features/sessions/create_widgets.dart';
import 'package:tikum/features/sessions/host_session_view.dart';
import 'package:tikum/main.dart';

import 'test_app.dart';

/// Answers from the sample backend and records the requests that save a
/// session. With [refuse] it refuses a POST /sessions with a `400
/// VALIDATION_FAILED` on that field (conventions.md § Errors). With
/// [loseAnswer] the first one is stored but its answer never arrives, and
/// the next ones get the API's answer to a repeat (sessions.md § Repeating
/// a create). With [refuseCover] it no longer finds the uploaded cover
/// (uploads.md § Referencing an uploaded file). GET of the created session
/// waits for [answerGet], then has another distance than the POST's answer:
/// only the GET sends the location.
class _Transport implements ApiTransport {
  _Transport(
    this._backend, {
    this.refuse,
    this.loseAnswer = false,
    this.refuseCover = false,
    this.answerGet,
  });

  final SampleBackend _backend;
  final String? refuse;
  final bool loseAnswer;
  final bool refuseCover;
  final Completer<void>? answerGet;
  final posts = <Object?>[];
  final patches = <(String, Object?)>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'PATCH') patches.add((path, body));
    if (method == 'POST' && path == '/sessions') {
      posts.add(body);
      final stored = posts.first! as Map;
      if (loseAnswer && posts.length == 1) {
        await _backend.handle(method, path, query: query, body: body);
        throw const TikumApiException(
          0,
          connectionErrorMessage,
          code: TikumApiException.networkUnavailable,
        );
      }
      if (loseAnswer && (body! as Map)['id'] == stored['id']) {
        if (!mapEquals(body as Map, stored)) {
          throw const TikumApiException(
            409,
            'Another session has this id',
            code: 'SESSION_ID_CONFLICT',
          );
        }
        return _backend.handle('GET', '/sessions/${stored['id']}');
      }
      if (refuseCover) {
        throw const TikumApiException(
          400,
          'Something went wrong.',
          code: 'INVALID_FILE_PATH',
        );
      }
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
    if (answerGet case final answer?
        when method == 'GET' &&
            posts.isNotEmpty &&
            path == '/sessions/${(posts.first! as Map)['id']}') {
      await answer.future;
      final session = await _backend.handle(method, path, query: query);
      return {...session! as Map<String, Object?>, 'distance_km': 3.2};
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// Picks a photo, but loses the connection while it uploads, until
/// [online]. An upload waits for [gate].
class _OfflineUploader implements MediaUploader {
  _OfflineUploader({this.online = false, this.gate});

  bool online;
  final Completer<void>? gate;
  int uploads = 0;

  @override
  Future<PickedImage?> pickImage({
    bool camera = false,
    double maxWidth = photoMaxWidth,
  }) async => PickedImage(
    File('assets/images/sessions/board-game-night.jpg').readAsBytesSync(),
    'image/jpeg',
  );

  @override
  Future<String> upload(
    PickedMedia media, {
    required String purpose,
    Map<String, String> fields = const {},
    UploadProgress? onProgress,
  }) async {
    uploads++;
    await gate?.future;
    if (online) return '${fields['session_id']}/cover.jpg';
    throw uploadFailure(
      const SocketException('Connection reset by peer'),
      media,
    );
  }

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
          () => AuthNotifier(const Ready(sampleUserId)),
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

  for (final from in ['hostAgain=s1', 'draft=d-futsal-night']) {
    testWidgets('a cover that fails to upload publishes nothing, and Create '
        'again publishes with it: $from', (tester) async {
      late _Transport transport;
      final uploader = _OfflineUploader();
      await _open(
        tester,
        '/create/new',
        (backend) => transport = _Transport(backend),
        uploader: uploader,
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
      transport.patches.clear();
      GoRouter.of(page).go('/create/new?$from');
      await tester.pumpAndSettle();
      if (from.startsWith('draft')) {
        await tester.tap(find.text('Cover photo'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Choose a photo'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Create session').last);
      await tester.pumpAndSettle();

      expect(find.text(connectionErrorMessage), findsOneWidget);
      expect(find.byType(CreateSessionScreen), findsOneWidget);
      expect(transport.posts, isEmpty);
      expect(transport.patches, isEmpty);

      uploader.online = true;
      await tester.tap(find.text('Create session').last);
      await tester.pumpAndSettle();

      expect(find.byType(CreateSessionScreen), findsNothing);
      if (from.startsWith('draft')) {
        final (path, body) = transport.patches.single;
        expect(path, '/sessions/d-futsal-night');
        expect(
          body,
          allOf(
            containsPair('status', 'open'),
            containsPair('cover_photo_path', 'd-futsal-night/cover.jpg'),
          ),
        );
      } else {
        final body = transport.posts.single! as Map;
        expect(body['cover_photo_path'], '${body['id']}/cover.jpg');
      }
    });
  }

  testWidgets("the new session's page shows what Create answered while it "
      'loads, and the loaded session changes nothing on it', (tester) async {
    final answerGet = Completer<void>();
    await _open(
      tester,
      '/create/new?hostAgain=s1',
      (backend) => _Transport(backend, answerGet: answerGet),
    );
    final page = find.byType(HostSessionView);
    final toast = find.text('Session created');
    final ticket = find.byKey(const ValueKey('host-ticket-print'));

    // How far the ticket is out, and each time the toast comes or goes.
    final out = <double>[];
    final toasts = <bool>[];
    Future<void> frames(int count) async {
      for (var i = 0; i < count; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (ticket.evaluate().isNotEmpty) {
          out.add(tester.widget<Align>(ticket).heightFactor!);
        }
        final shown = toast.evaluate().isNotEmpty;
        if (toasts.isEmpty || toasts.last != shown) toasts.add(shown);
      }
    }

    // Every text and picture on the page, and where it is.
    List<(String, Rect)> look() => [
      for (final element
          in find
              .descendant(
                of: page,
                matching: find.byWidgetPredicate(
                  (w) => w is RichText || w is Image,
                ),
              )
              .evaluate())
        (
          switch (element.widget) {
            RichText(:final text) => text.toPlainText(),
            Image(:final image) => '$image',
            _ => '',
          },
          tester.getRect(find.byElementPredicate((e) => e == element)),
        ),
    ];

    await tester.tap(find.text('Create session').last);
    await frames(120);
    expect(find.byType(CreateSessionScreen), findsNothing);
    expect(page, findsOneWidget);
    expect(find.byType(TikumSessionSkeleton), findsNothing);
    expect(tester.widget<HostSessionView>(page).session.distanceKm, isNull);
    expect(toasts, [false, true]);
    expect(out.last, 1);
    final before = look();
    expect(
      before.map((e) => e.$1),
      containsAll([
        'Board Game Night',
        contains('board-game-night.jpg'),
        'Edit',
      ]),
    );

    answerGet.complete();
    await frames(30);
    expect(tester.widget<HostSessionView>(page).session.distanceKm, 3.2);
    expect(look(), before);
    expect(toasts, [false, true]);
    expect(out, [...out]..sort(), reason: 'the ticket prints once');
  });

  // sessions.md § Repeating a create.
  for (final edited in [false, true]) {
    testWidgets('Create again after a lost answer opens the session the first '
        'try stored${edited ? ', with what changed since' : ''}', (
      tester,
    ) async {
      late _Transport transport;
      await _open(
        tester,
        '/create/new?hostAgain=s1',
        (backend) => transport = _Transport(backend, loseAnswer: true),
      );
      await tester.tap(find.text('Create session').last);
      await tester.pumpAndSettle();
      expect(find.byType(CreateSessionScreen), findsOneWidget);
      final id = (transport.posts.single! as Map)['id'];

      if (edited) await _type(tester, 'Session name', 'Board Game Night 2');
      await tester.tap(find.text('Create session').last);
      await tester.pumpAndSettle();

      expect(find.byType(CreateSessionScreen), findsNothing);
      expect(transport.posts, hasLength(2));
      expect((transport.posts.last! as Map)['id'], id);
      expect(transport.patches.map((p) => p.$1), [if (edited) '/sessions/$id']);
      expect(
        find.text(edited ? 'Board Game Night 2' : 'Board Game Night'),
        findsWidgets,
      );
    });
  }

  testWidgets('Create again with a change the API refuses opens the session '
      'the first try stored', (tester) async {
    late _Transport transport;
    await _open(
      tester,
      '/create/new?hostAgain=s1',
      (backend) => transport = _Transport(backend, loseAnswer: true),
    );
    await tester.tap(find.text('Create session').last);
    await tester.pumpAndSettle();

    // A higher minimum is an important change.
    await _type(tester, 'Min people', '7');
    await tester.tap(find.text('Create session').last);
    await tester.pumpAndSettle();

    expect(find.byType(CreateSessionScreen), findsNothing);
    expect(
      find.text('This session was already created. Check the details.'),
      findsOneWidget,
    );
    expect(find.text('Board Game Night'), findsWidgets);
    expect(transport.patches, hasLength(1));
  });

  testWidgets('a draft saved after a Create whose answer was lost leaves the '
      'published session alone', (tester) async {
    late _Transport transport;
    await _open(
      tester,
      '/create/new?hostAgain=s1',
      (backend) => transport = _Transport(backend, loseAnswer: true),
    );
    await tester.tap(find.text('Create session').last);
    await tester.pumpAndSettle();

    await _type(tester, 'Session name', 'Not ready yet');
    await _saveDraft(tester);
    await tester.pumpAndSettle();

    expect(transport.patches, isEmpty);
    expect(find.byType(CreateSessionScreen), findsNothing);
    expect(
      find.text('This session was already created. Check the details.'),
      findsOneWidget,
    );
    expect(find.text('Board Game Night'), findsWidgets);
  });

  testWidgets('uploads the cover again once the API no longer finds it', (
    tester,
  ) async {
    late _Transport transport;
    final uploader = _OfflineUploader(online: true);
    await _open(
      tester,
      '/create/new?hostAgain=s1',
      (backend) => transport = _Transport(backend, refuseCover: true),
      uploader: uploader,
    );
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Create session').last);
      await tester.pumpAndSettle();
    }

    expect(transport.posts, hasLength(2));
    expect(uploader.uploads, 2);
  });

  testWidgets("the cover can't be changed while it uploads", (tester) async {
    final uploader = _OfflineUploader(online: true, gate: Completer());
    await _open(
      tester,
      '/create/new?hostAgain=s1',
      _Transport.new,
      uploader: uploader,
    );
    await tester.tap(find.text('Create session').last);
    await tester.pump();

    await tester.ensureVisible(find.text('Cover photo'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Cover photo'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Choose a photo'), findsNothing);

    uploader.gate!.complete();
    await tester.pumpAndSettle();
  });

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

    testWidgets('stays on the form when the cover loses the connection, and '
        'saves without it once removed', (tester) async {
      late _Transport transport;
      await _open(
        tester,
        '/create/new',
        (backend) => transport = _Transport(backend),
        uploader: _OfflineUploader(),
      );
      await tester.tap(find.text('Cover photo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a photo'));
      await tester.pumpAndSettle();

      await _saveDraft(tester);
      await tester.pumpAndSettle();
      expect(transport.posts, isEmpty);
      expect(find.byType(CreateSessionScreen), findsOneWidget);
      expect(find.text(connectionErrorMessage), findsOneWidget);

      await tester.tap(find.text('Cover photo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove photo'));
      await tester.pumpAndSettle();
      await _type(tester, 'Session name', 'Badminton Doubles');
      await _saveDraft(tester);
      await tester.pumpAndSettle();
      expect(transport.posts, hasLength(1));
      expect(find.byType(CreateSessionScreen), findsNothing);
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
