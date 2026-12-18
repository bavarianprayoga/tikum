import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/motion.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/icon_switcher.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/core/widgets/rows.dart';
import 'package:tikum/core/widgets/touch_target.dart';

Future<void> _pump(WidgetTester tester, Widget child, {bool reduced = false}) =>
    tester.pumpWidget(
      MaterialApp(
        theme: tikumTheme(),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: Scaffold(body: Center(child: child)),
          ),
        ),
      ),
    );

void main() {
  group('hold to confirm', () {
    Future<List<String>> pumpDialog(WidgetTester tester) async {
      final log = <String>[];
      await _pump(
        tester,
        TikumDialog(
          title: 'Delete your account?',
          cancelLabel: 'Keep',
          confirmLabel: 'Delete account',
          holdLabel: 'Hold to delete',
          onConfirm: () => log.add('deleted'),
        ),
      );
      return log;
    }

    Finder button() => find.byType(TikumHoldButton);

    testWidgets('a tap or a short hold does nothing but says what to do', (
      tester,
    ) async {
      final log = await pumpDialog(tester);
      await tester.tap(button());
      await tester.pumpAndSettle();
      final finger = await tester.startGesture(tester.getCenter(button()));
      await tester.pump(const Duration(milliseconds: 1000));
      await finger.up();
      await tester.pumpAndSettle();
      expect(log, isEmpty);
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.ancestor(
                of: find.text('Keep holding'),
                matching: find.byType(AnimatedOpacity),
              ),
            )
            .opacity,
        1,
      );
    });

    testWidgets('a full hold confirms once', (tester) async {
      final log = await pumpDialog(tester);
      final finger = await tester.startGesture(tester.getCenter(button()));
      await tester.pump();
      await tester.pump(TikumMotion.hold + const Duration(milliseconds: 20));
      await finger.up();
      await tester.pumpAndSettle();
      expect(log, ['deleted']);
    });

    testWidgets('a finger that slides off lets go', (tester) async {
      final log = await pumpDialog(tester);
      final finger = await tester.startGesture(tester.getCenter(button()));
      await tester.pump(const Duration(milliseconds: 600));
      await finger.moveBy(const Offset(0, -200));
      await tester.pump(TikumMotion.hold);
      await finger.up();
      await tester.pumpAndSettle();
      expect(log, isEmpty);
    });

    testWidgets('a screen reader activates it like any button', (tester) async {
      final semantics = tester.ensureSemantics();
      final log = await pumpDialog(tester);
      tester.semantics.tap(find.semantics.byLabel('Delete account'));
      expect(log, ['deleted']);
      semantics.dispose();
    });
  });

  group('switch', () {
    // The track fills the stack; the thumb is the last Positioned.
    Positioned thumb(WidgetTester tester) => tester.widget<Positioned>(
      find
          .descendant(
            of: find.byType(TikumToggle),
            matching: find.byType(Positioned),
          )
          .last,
    );

    Future<bool Function()> pumpSwitch(
      WidgetTester tester, {
      bool reduced = false,
      bool keep = false,
    }) async {
      var on = false;
      await _pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) => TikumToggle(
            value: on,
            onChanged: (v) {
              if (!keep) setState(() => on = v);
            },
          ),
        ),
        reduced: reduced,
      );
      return () => on;
    }

    testWidgets('widens under the finger, then settles round', (tester) async {
      final on = await pumpSwitch(tester);
      final finger = await tester.startGesture(
        tester.getCenter(find.byType(TikumToggle)),
      );
      await tester.pumpAndSettle();
      expect(thumb(tester).width, 27);
      await finger.up();
      await tester.pumpAndSettle();
      expect(on(), isTrue);
      expect((thumb(tester).left, thumb(tester).width), (21, 20));
    });

    testWidgets('a tap springs the thumb across, not in one frame', (
      tester,
    ) async {
      await pumpSwitch(tester);
      await tester.tap(find.byType(TikumToggle));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(thumb(tester).left, inExclusiveRange(3, 21));
      await tester.pumpAndSettle();
      expect(thumb(tester).left, 21);
    });

    testWidgets('jumps under reduced motion', (tester) async {
      await pumpSwitch(tester, reduced: true);
      await tester.tap(find.byType(TikumToggle));
      await tester.pump();
      expect((thumb(tester).left, thumb(tester).width), (21, 20));
    });

    testWidgets('a drag across turns it on and the thumb settles there', (
      tester,
    ) async {
      final on = await pumpSwitch(tester);
      await tester.drag(find.byType(TikumToggle), const Offset(40, 0));
      await tester.pumpAndSettle();
      expect(on(), isTrue);
      expect((thumb(tester).left, thumb(tester).width), (21, 20));
    });

    testWidgets('a short drag goes back to where it was', (tester) async {
      final on = await pumpSwitch(tester);
      final center = tester.getCenter(find.byType(TikumToggle));
      final finger = await tester.startGesture(center);
      await finger.moveBy(const Offset(20, 0));
      await finger.moveBy(const Offset(4, 0));
      await tester.pump();
      expect(thumb(tester).left, greaterThan(3));
      await finger.up();
      await tester.pumpAndSettle();
      expect(on(), isFalse);
      expect(thumb(tester).left, 3);
    });

    testWidgets('a parent that keeps the value gets its thumb back', (
      tester,
    ) async {
      final on = await pumpSwitch(tester, keep: true);
      await tester.drag(find.byType(TikumToggle), const Offset(40, 0));
      await tester.pumpAndSettle();
      expect(on(), isFalse);
      expect(thumb(tester).left, 3);
    });
  });

  group('button', () {
    Opacity? check(WidgetTester tester) => tester
        .widgetList<Opacity>(
          find.ancestor(
            of: find.byWidgetPredicate(
              (w) => w is TikumIcon && w.icon == TikumIcons.check,
            ),
            matching: find.byType(Opacity),
          ),
        )
        .firstOrNull;

    testWidgets('done shows a check, undimmed, and takes no taps', (
      tester,
    ) async {
      var taps = 0;
      Widget build({bool done = false}) =>
          TikumButton(label: 'Save', done: done, onPressed: () => taps++);
      await _pump(tester, build());
      expect(check(tester), isNull);
      await _pump(tester, build(done: true));
      await tester.pumpAndSettle();
      expect(check(tester)!.opacity, 1);
      await tester.tap(find.byType(TikumButton));
      expect(taps, 0);
    });

    testWidgets('a done label replaces the label', (tester) async {
      Widget build(bool done) => TikumButton(
        label: 'Copy link',
        doneLabel: 'Copied',
        done: done,
        expand: false,
        onPressed: () {},
      );
      await _pump(tester, build(false));
      expect(find.text('Copied'), findsNothing);
      await _pump(tester, build(true));
      await tester.pumpAndSettle();
      expect(find.text('Copied'), findsOneWidget);
      expect(find.text('Copy link'), findsNothing);
    });
  });

  group('touch area', () {
    testWidgets('a small button and a chip answer 48 px', (tester) async {
      for (final (type, control) in <(Type, Widget Function(VoidCallback))>[
        (
          TikumButton,
          (tap) => TikumButton(
            label: 'Accept',
            size: TikumButtonSize.small,
            expand: false,
            onPressed: tap,
          ),
        ),
        (
          TikumChip,
          (tap) => TikumChip(label: 'Fee', selected: false, onTap: tap),
        ),
      ]) {
        var taps = 0;
        await _pump(tester, control(() => taps++));
        final box = tester.getRect(find.byType(type));
        expect(box.height, lessThan(40), reason: 'same look');
        await tester.tapAt(box.center + const Offset(0, 23));
        await tester.tapAt(box.center - const Offset(0, 23));
        expect(taps, 2, reason: '$type');
        await tester.tapAt(box.center + const Offset(0, 26));
        expect(taps, 2, reason: '$type');
      }
    });

    testWidgets('its reach can be uneven', (tester) async {
      var taps = 0;
      await _pump(
        tester,
        TikumTouchTarget(
          reach: const EdgeInsets.only(left: 20),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            child: const SizedBox.square(dimension: 20),
          ),
        ),
      );
      final box = tester.getRect(find.byType(TikumTouchTarget));
      await tester.tapAt(box.centerLeft - const Offset(18, 0));
      expect(taps, 1);
      await tester.tapAt(box.centerRight + const Offset(4, 0));
      expect(taps, 1);
    });

    testWidgets('the clear icon of a search field', (tester) async {
      final text = TextEditingController(text: 'futsal');
      addTearDown(text.dispose);
      await _pump(
        tester,
        SizedBox(width: 300, child: TikumSearchField(controller: text)),
      );
      await tester.pumpAndSettle();
      final icon = tester.getCenter(
        find.byWidgetPredicate(
          (w) => w is TikumIcon && w.icon == TikumIcons.clear,
        ),
      );
      await tester.tapAt(icon - const Offset(22, 0));
      await tester.pumpAndSettle();
      expect(text.text, isEmpty);
    });
  });

  group('distance slider', () {
    double thumbWidth(WidgetTester tester) => tester
        .widgetList<Positioned>(
          find.descendant(
            of: find.byType(TikumDistanceSlider),
            matching: find.byType(Positioned),
          ),
        )
        .elementAt(2)
        .width!;

    Future<TestGesture> dragPastTheEnd(WidgetTester tester) async {
      final box = tester.getRect(find.byType(TikumDistanceSlider));
      final finger = await tester.startGesture(box.center);
      await finger.moveTo(box.centerRight - const Offset(10, 0));
      await finger.moveTo(box.centerRight + const Offset(60, 0));
      await tester.pump();
      return finger;
    }

    Widget slider() => StatefulBuilder(
      builder: (context, setState) => SizedBox(
        width: 300,
        child: TikumDistanceSlider(valueKm: 20, onChanged: (_) {}),
      ),
    );

    testWidgets('stretches past an end and springs back', (tester) async {
      await _pump(tester, slider());
      final finger = await dragPastTheEnd(tester);
      expect(thumbWidth(tester), greaterThan(25));
      await finger.up();
      await tester.pumpAndSettle();
      expect(thumbWidth(tester), 20);
    });

    testWidgets('stops dead under reduced motion', (tester) async {
      await _pump(tester, slider(), reduced: true);
      final finger = await dragPastTheEnd(tester);
      expect(thumbWidth(tester), 20);
      await finger.up();
    });
  });

  testWidgets('icons melt: the old one leaves, and takes no taps', (
    tester,
  ) async {
    Widget build(TikumIcons icon) =>
        TikumIconSwitcher(value: icon, child: TikumIcon(icon));
    await _pump(tester, build(TikumIcons.eye));
    await _pump(tester, build(TikumIcons.eyeOff));
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byType(TikumIcon), findsNWidgets(2));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TikumIcon>(find.byType(TikumIcon)).icon,
      TikumIcons.eyeOff,
    );
  });

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });
}
