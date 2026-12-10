import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/motion.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/auth/signup_screen.dart';
import 'package:tikum/features/sessions/create_session_screen.dart';
import 'package:tikum/features/sessions/create_widgets.dart';
import 'package:tikum/features/sessions/edit_session_screen.dart';

import '../test_app.dart';

/// Answers from the sample backend.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) => _backend.handle(method, path, query: query, body: body);
}

Future<void> _pump(
  WidgetTester tester,
  Widget screen, {
  bool reduced = false,
  bool signedIn = true,
  Size size = const Size(412, 917),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  final router = GoRouter(
    routes: [GoRoute(path: '/', builder: (context, state) => screen)],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: _Transport(backend)),
        ),
        authProvider.overrideWith(
          () => AuthNotifier(AuthState(signedIn: signedIn)),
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

/// The form's scroll view: the nearest Scrollable above [field].
Finder _scrollableOf(Finder field) =>
    find.ancestor(of: field, matching: find.byType(Scrollable)).first;

ScrollPosition _position(WidgetTester tester, Finder scrollable) =>
    tester.state<ScrollableState>(scrollable).position;

Future<void> _jumpToBottom(WidgetTester tester, Finder scrollable) async {
  final position = _position(tester, scrollable);
  expect(position.maxScrollExtent, greaterThan(0));
  position.jumpTo(position.maxScrollExtent);
  await tester.pump();
}

/// Whether [field] lies wholly inside the scroll view's visible area.
bool _visible(WidgetTester tester, Finder field, Finder scrollable) {
  final viewport = tester.getRect(scrollable);
  final rect = tester.getRect(field);
  return rect.top >= viewport.top - 0.5 && rect.bottom <= viewport.bottom + 0.5;
}

/// Scroll offsets over 40 frames of 16 ms.
Future<List<double>> _samplePixels(
  WidgetTester tester,
  Finder scrollable,
) async {
  final samples = <double>[];
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    samples.add(_position(tester, scrollable).pixels);
  }
  return samples;
}

void main() {
  group('Submitting with errors scrolls to the first one', () {
    testWidgets('create scrolls the empty title into view', (tester) async {
      await _pump(tester, const CreateSessionScreen());
      final name = find.widgetWithText(TikumTextField, 'Session name *');
      final scrollable = _scrollableOf(name);
      await _jumpToBottom(tester, scrollable);
      final bottom = _position(tester, scrollable).pixels;
      expect(_visible(tester, name, scrollable), isFalse);

      await tester.tap(find.text('Create session').last);
      await tester.pump();
      final pixels = await _samplePixels(tester, scrollable);
      await tester.pumpAndSettle();

      final end = _position(tester, scrollable).pixels;
      expect(end, lessThan(bottom));
      // It glides there rather than jumping.
      expect(pixels.any((p) => p < bottom - 1 && p > end + 1), isTrue);
      expect(_visible(tester, name, scrollable), isTrue);
      expect(find.text('Give your session a name'), findsOneWidget);
    });

    testWidgets('edit scrolls to its first error', (tester) async {
      await _pump(tester, const EditSessionScreen(sessionId: 's1'));
      final name = find.widgetWithText(TikumTextField, 'Session name');
      expect(name, findsOneWidget);
      await tester.enterText(
        find.descendant(of: name, matching: find.byType(EditableText)),
        '',
      );
      await tester.pump();
      final scrollable = _scrollableOf(name);
      await _jumpToBottom(tester, scrollable);
      expect(_visible(tester, name, scrollable), isFalse);

      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      expect(_visible(tester, name, scrollable), isTrue);
      expect(find.text('Give your session a name'), findsOneWidget);
    });

    testWidgets('sign-up scrolls to the first error with the keyboard up', (
      tester,
    ) async {
      await _pump(
        tester,
        const SignupScreen(),
        signedIn: false,
        size: const Size(412, 700),
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();

      final name = find.widgetWithText(TikumTextField, 'Name');
      final scrollable = _scrollableOf(name);
      await _jumpToBottom(tester, scrollable);
      expect(_visible(tester, name, scrollable), isFalse);

      await tester.tap(find.text('Sign up'));
      await tester.pumpAndSettle();

      expect(tester.widget<TikumTextField>(name).errorText, isNotNull);
      expect(_visible(tester, name, scrollable), isTrue);
    });

    testWidgets('picker field error is announced and its border animates', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      String? error;
      late StateSetter update;
      await tester.pumpWidget(
        MaterialApp(
          theme: tikumTheme(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return SessionPickerField(
                  label: 'Category *',
                  hint: 'Choose',
                  errorText: error,
                  onTap: () {},
                );
              },
            ),
          ),
        ),
      );
      final box = find.descendant(
        of: find.byType(SessionPickerField),
        matching: find.byType(AnimatedContainer),
      );
      expect(box, findsOneWidget);
      expect(tester.widget<AnimatedContainer>(box).duration, TikumMotion.short);

      update(() => error = 'Pick one please');
      await tester.pump();
      // The message line grows in rather than appearing at full height.
      expect(find.text('Pick one please'), findsOneWidget);
      await tester.pumpAndSettle();

      final decoration =
          tester.widget<AnimatedContainer>(box).decoration! as BoxDecoration;
      expect((decoration.border! as Border).top.color, TikumColors.alert);
      final node = find.semantics.byLabel('Pick one please').evaluate().single;
      expect(node, isSemantics(isLiveRegion: true));
      handle.dispose();
    });

    testWidgets('reduced motion: the form jumps to the error', (tester) async {
      await _pump(tester, const CreateSessionScreen(), reduced: true);
      final name = find.widgetWithText(TikumTextField, 'Session name *');
      final scrollable = _scrollableOf(name);
      await _jumpToBottom(tester, scrollable);
      final bottom = _position(tester, scrollable).pixels;

      await tester.tap(find.text('Create session').last);
      await tester.pump();
      final pixels = await _samplePixels(tester, scrollable);
      await tester.pumpAndSettle();

      final end = _position(tester, scrollable).pixels;
      expect(end, lessThan(bottom));
      expect(
        pixels.every((p) => (p - bottom).abs() < 0.5 || (p - end).abs() < 0.5),
        isTrue,
      );
      expect(pixels.last, moreOrLessEquals(end, epsilon: 0.5));
      expect(_visible(tester, name, scrollable), isTrue);
      expect(
        tester
            .widget<AnimatedContainer>(
              find
                  .descendant(
                    of: find.widgetWithText(SessionPickerField, 'Category *'),
                    matching: find.byType(AnimatedContainer),
                  )
                  .first,
            )
            .duration,
        Duration.zero,
      );
    });
  });
}
