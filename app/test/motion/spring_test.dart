import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/motion.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';

/// Owns an unbounded controller (px) under a MediaQuery that may ask for
/// less motion.
class _Host extends StatefulWidget {
  const _Host({super.key});

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> with SingleTickerProviderStateMixin {
  late final controller = AnimationController.unbounded(vsync: this);

  TickerFuture springTo(double target, {double velocity = 0}) =>
      TikumMotion.springTo(context, controller, target, velocity: velocity);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

Future<_HostState> _pumpHost(
  WidgetTester tester, {
  bool reduced = false,
}) async {
  final key = GlobalKey<_HostState>();
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: _Host(key: key),
    ),
  );
  return key.currentState!;
}

void main() {
  group('springTo', () {
    testWidgets('reduced motion jumps straight to the target', (tester) async {
      final host = await _pumpHost(tester, reduced: true);
      host.controller.value = 84;
      host.springTo(0, velocity: 1500);
      expect(host.controller.value, 0);
      expect(host.controller.isAnimating, isFalse);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  });

  group('swipe to reply', () {
    Future<List<String>> pumpBubble(WidgetTester tester) async {
      final replies = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: tikumTheme(),
          // In a list, as in a chat: a touch that doesn't swipe goes
          // to the list, and the swipe is cancelled.
          home: Scaffold(
            body: ListView(
              children: [
                Align(
                  alignment: Alignment.topLeft,
                  child: TikumSwipeToReply(
                    onReply: () => replies.add('reply'),
                    child: const SizedBox(
                      width: 200,
                      height: 40,
                      child: Text('hello'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      return replies;
    }

    double x(WidgetTester tester) => tester.getTopLeft(find.text('hello')).dx;

    Future<void> swipe(WidgetTester tester) async {
      final finger = await tester.startGesture(const Offset(20, 20));
      await finger.moveBy(const Offset(30, 0));
      await finger.moveBy(const Offset(80, 0));
      await tester.pump();
      expect(x(tester), greaterThan(TikumSwipeToReply.trigger));
      await finger.up();
    }

    testWidgets('let go past the trigger, it replies and springs back', (
      tester,
    ) async {
      final replies = await pumpBubble(tester);
      await swipe(tester);
      expect(replies, ['reply']);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(x(tester), greaterThan(0));
      await tester.pumpAndSettle();
      expect(x(tester), 0);
    });

    testWidgets('a new touch catches it mid-flight', (tester) async {
      await pumpBubble(tester);
      await swipe(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      final caught = x(tester);
      expect(caught, greaterThan(0));
      // On the bubble, where it is now.
      final finger = await tester.startGesture(Offset(caught + 20, 20));
      await tester.pump(const Duration(milliseconds: 200));
      expect(x(tester), caught);
      // Not a swipe after all: it lets go again.
      await finger.up();
      await tester.pumpAndSettle();
      expect(x(tester), 0);
    });
  });
}
