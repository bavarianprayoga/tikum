import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/media_uploader.dart';
import 'package:tikum/core/motion.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/core/widgets/rows.dart';
import 'package:tikum/features/sessions/create_widgets.dart';
import 'package:tikum/features/sessions/host_pickers.dart';
import 'package:tikum/features/users/edit_profile_screen.dart';

import '../test_app.dart';

/// A 1x1 PNG, so Image.memory has real bytes.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

/// Picks [_png]; each upload waits for [answer] and reports through the
/// captured [onProgress].
class _FakeUploader implements ProgressMediaUploader {
  Completer<String> answer = Completer<String>();
  UploadProgress? onProgress;

  @override
  Future<PickedImage?> pickImage() async => PickedImage(_png, 'image/png');

  @override
  Future<String> uploadWithProgress(
    PickedMedia media, {
    required String purpose,
    Map<String, String> fields = const {},
    UploadProgress? onProgress,
  }) {
    this.onProgress = onProgress;
    return answer.future;
  }

  @override
  Future<String> upload(
    PickedMedia media, {
    required String purpose,
    Map<String, String> fields = const {},
  }) => uploadWithProgress(media, purpose: purpose, fields: fields);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// [build] in a themed app; [reduced] turns on "remove animations".
Future<void> _pumpWidget(
  WidgetTester tester,
  Widget Function(BuildContext context, StateSetter setState) build, {
  bool reduced = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: tikumTheme(),
      home: MediaQuery(
        data: const MediaQueryData(size: Size(412, 917))
            .copyWith(disableAnimations: reduced),
        child: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: StatefulBuilder(builder: build),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Color _borderOf(WidgetTester tester, Finder field) {
  final box = tester.widget<AnimatedContainer>(
    find.descendant(of: field, matching: find.byType(AnimatedContainer)).first,
  );
  return ((box.decoration! as BoxDecoration).border! as Border).top.color;
}

/// Samples [read] over [frames] frames of 16 ms.
Future<List<T>> _sample<T>(
  WidgetTester tester,
  T Function() read, {
  int frames = 20,
}) async {
  final samples = <T>[];
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    samples.add(read());
  }
  return samples;
}

Finder _memoryImage() =>
    find.byWidgetPredicate((w) => w is Image && w.image is MemoryImage);

Future<_FakeUploader> _pumpEditProfile(WidgetTester tester) async {
  tester.view.physicalSize = const Size(412, 917);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final uploader = _FakeUploader();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(fileBackedApi()),
        mediaUploaderProvider.overrideWithValue(uploader),
      ],
      child: MaterialApp(theme: tikumTheme(), home: const EditProfileScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return uploader;
}

Future<void> _pickDevicePhoto(WidgetTester tester) async {
  await tester.tap(find.text('Change photo'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Choose from device'));
  await tester.pump();
  await tester.pump();
}

AnimatedOpacity _uploadLayer(WidgetTester tester) => tester
    .widget<AnimatedOpacity>(find.byKey(const ValueKey('photo-upload-layer')));

double? _ringValue(WidgetTester tester) => tester
    .widget<CircularProgressIndicator>(
      find.descendant(
        of: find.byKey(const ValueKey('photo-upload-layer')),
        matching: find.byType(CircularProgressIndicator),
      ),
    )
    .value;

void main() {
  group('Small value changes', () {
    testWidgets('end time crossfades when start moves it', (tester) async {
      var end = '20:00';
      await _pumpWidget(
        tester,
        (context, setState) => Column(
          children: [
            SessionPickerField(label: 'End', value: end, onTap: () {}),
            TextButton(
              onPressed: () => setState(() => end = '21:30'),
              child: const Text('move'),
            ),
          ],
        ),
      );
      final field = find.byType(SessionPickerField);
      final idle = _borderOf(tester, field);

      await tester.tap(find.text('move'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 50));
      // Mid-crossfade both values are on screen, and the border is tinted.
      expect(
        find.descendant(of: field, matching: find.text('20:00')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: field, matching: find.text('21:30')),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(_borderOf(tester, field), const Color(0xFFB7A3F0));

      await tester.pumpAndSettle();
      expect(
        find.descendant(of: field, matching: find.text('20:00')),
        findsNothing,
      );
      expect(
        find.descendant(of: field, matching: find.text('21:30')),
        findsOneWidget,
      );
      expect(_borderOf(tester, field), idle);
    });

    testWidgets('the new value rises 4 px into place', (tester) async {
      var end = '20:00';
      await _pumpWidget(
        tester,
        (context, setState) => Column(
          children: [
            SessionPickerField(label: 'End', value: end, onTap: () {}),
            TextButton(
              onPressed: () => setState(() => end = '21:30'),
              child: const Text('move'),
            ),
          ],
        ),
      );
      final restTop = tester.getTopLeft(find.text('20:00')).dy;

      await tester.tap(find.text('move'));
      await tester.pump();
      final tops = await _sample(
        tester,
        () => tester.getTopLeft(find.text('21:30')).dy,
      );
      expect(tops.any((y) => y > restTop + 0.5 && y <= restTop + 4), isTrue);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('21:30')).dy,
        moreOrLessEquals(restTop, epsilon: 0.01),
      );
    });

    testWidgets('host picker value crossfades and tints its border', (
      tester,
    ) async {
      var end = 'Sat 14 Nov, 20:00';
      await _pumpWidget(
        tester,
        (context, setState) => Column(
          children: [
            HostPickerField(label: 'End', value: end, onTap: () {}),
            TextButton(
              onPressed: () => setState(() => end = 'Sat 14 Nov, 21:30'),
              child: const Text('move'),
            ),
          ],
        ),
      );
      final field = find.byType(HostPickerField);
      final idle = _borderOf(tester, field);

      await tester.tap(find.text('move'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.descendant(of: field, matching: find.text('Sat 14 Nov, 20:00')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: field, matching: find.text('Sat 14 Nov, 21:30')),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(_borderOf(tester, field), const Color(0xFFB7A3F0));

      await tester.pumpAndSettle();
      expect(
        find.descendant(of: field, matching: find.text('Sat 14 Nov, 20:00')),
        findsNothing,
      );
      expect(_borderOf(tester, field), idle);
    });

    testWidgets('the tint is Accent in light mode', (tester) async {
      var end = '20:00';
      await tester.pumpWidget(
        MaterialApp(
          theme: tikumTheme(Brightness.light),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Column(
                children: [
                  SessionPickerField(label: 'End', value: end, onTap: () {}),
                  TextButton(
                    onPressed: () => setState(() => end = '21:30'),
                    child: const Text('move'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('move'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        _borderOf(tester, find.byType(SessionPickerField)),
        TikumPalette.light.accent,
      );
      await tester.pumpAndSettle();
    });

    testWidgets('interest tick scales in', (tester) async {
      var selected = false;
      await _pumpWidget(
        tester,
        (context, setState) => TikumInterestRow(
          label: 'Sports',
          activities: 'Futsal, badminton',
          imagePath: 'assets/images/categories/sports.jpg',
          categoryColor: TikumColors.violet,
          selected: selected,
          onTap: () => setState(() => selected = !selected),
        ),
      );
      AnimatedScale check() => tester.widget<AnimatedScale>(
        find.byKey(const ValueKey('interest-check')),
      );
      expect(check().scale, 0.6);

      await tester.tap(find.byType(TikumInterestRow));
      await tester.pump();
      expect(check().scale, 1);
      expect(check().duration, TikumMotion.short);
      expect(check().curve, TikumMotion.enter);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 50));
      final opacity = tester
          .widget<AnimatedOpacity>(
            find.descendant(
              of: find.byKey(const ValueKey('interest-check')),
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .opacity;
      expect(opacity, 1);
      await tester.pumpAndSettle();

      // Unticking uses the shorter exit.
      await tester.tap(find.byType(TikumInterestRow));
      await tester.pump();
      expect(check().scale, 0.6);
      expect(check().duration, TikumMotion.short * 0.7);
      await tester.pumpAndSettle();
    });

    testWidgets('chip fill fades', (tester) async {
      var selected = false;
      await _pumpWidget(
        tester,
        (context, setState) => Center(
          child: TikumChip(
            label: 'Sports',
            selected: selected,
            style: TikumChipStyle.category,
            categorySlug: 'sports',
            onTap: () => setState(() => selected = !selected),
          ),
        ),
      );
      Color fill() {
        final box = tester.widget<DecoratedBox>(
          find
              .descendant(
                of: find.byType(TikumChip),
                matching: find.byType(DecoratedBox),
              )
              .first,
        );
        return (box.decoration as ShapeDecoration).color!;
      }

      final before = fill();
      final after = TikumColors.category('sports');
      expect(before, isNot(after));

      await tester.tap(find.byType(TikumChip));
      await tester.pump();
      final fills = await _sample(tester, fill);
      expect(fills.any((c) => c != before && c != after), isTrue);
      await tester.pumpAndSettle();
      expect(fill(), after);
      expect(
        tester
            .widget<AnimatedContainer>(
              find.descendant(
                of: find.byType(TikumChip),
                matching: find.byType(AnimatedContainer),
              ),
            )
            .duration,
        TikumMotion.short,
      );
    });

    testWidgets('photo shows immediately with progress, then clears', (
      tester,
    ) async {
      final uploader = await _pumpEditProfile(tester);
      expect(_memoryImage(), findsNothing);

      await _pickDevicePhoto(tester);
      await tester.pumpAndSettle();
      // The picked photo is on screen before the upload ends, dimmed, with
      // a determinate ring.
      expect(_memoryImage(), findsOneWidget);
      expect(_uploadLayer(tester).opacity, 1);
      expect(_ringValue(tester), 0);

      uploader.onProgress!(50, 100);
      await tester.pump();
      expect(_ringValue(tester), 0.5);

      uploader.answer.complete('avatars/me.png');
      await tester.pump();
      await tester.pump();
      expect(_uploadLayer(tester).opacity, 0);
      expect(_uploadLayer(tester).duration, TikumMotion.medium);
      await tester.pumpAndSettle();
      expect(_memoryImage(), findsOneWidget);
    });

    testWidgets('failed upload restores the old photo', (tester) async {
      final uploader = await _pumpEditProfile(tester);
      expect(_memoryImage(), findsNothing);

      await _pickDevicePhoto(tester);
      await tester.pumpAndSettle();
      expect(_memoryImage(), findsOneWidget);

      uploader.answer.completeError(
        const TikumApiException(0, "Couldn't upload the photo. Try again."),
      );
      await tester.pump();
      await tester.pump();
      expect(_memoryImage(), findsNothing);
      expect(_uploadLayer(tester).opacity, 0);
      await tester.pumpAndSettle();
      expect(
        find.text("Couldn't upload the photo. Try again."),
        findsOneWidget,
      );
    });

    testWidgets('reduced motion', (tester) async {
      var end = '20:00';
      var selected = false;
      await _pumpWidget(
        tester,
        (context, setState) => Column(
          children: [
            SessionPickerField(label: 'End', value: end, onTap: () {}),
            TikumInterestRow(
              label: 'Sports',
              activities: 'Futsal, badminton',
              imagePath: 'assets/images/categories/sports.jpg',
              categoryColor: TikumColors.violet,
              selected: selected,
            ),
            TextButton(
              onPressed: () => setState(() {
                end = '21:30';
                selected = true;
              }),
              child: const Text('change'),
            ),
          ],
        ),
        reduced: true,
      );
      final restTop = tester.getTopLeft(find.text('20:00')).dy;

      await tester.tap(find.text('change'));
      await tester.pump();
      final switcher = tester.widget<AnimatedSwitcher>(
        find.ancestor(
          of: find.text('21:30'),
          matching: find.byType(AnimatedSwitcher),
        ),
      );
      expect(switcher.reverseDuration, Duration.zero);
      // No slide: the new value is in place from its first frame, and the
      // fade is at most 100 ms.
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        tester.getTopLeft(find.text('21:30')).dy,
        moreOrLessEquals(restTop, epsilon: 0.01),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('20:00'), findsNothing);

      final check = tester.widget<AnimatedScale>(
        find.byKey(const ValueKey('interest-check')),
      );
      expect(check.duration, Duration.zero);
      await tester.pumpAndSettle();
    });
  });
}
