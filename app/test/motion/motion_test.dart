import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/motion.dart';

/// Pumps a bare MediaQuery and returns a context below it.
Future<BuildContext> _context(
  WidgetTester tester, {
  required bool reduced,
}) async {
  late BuildContext context;
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: Builder(
        builder: (c) {
          context = c;
          return const SizedBox.shrink();
        },
      ),
    ),
  );
  return context;
}

void main() {
  test('tokens', () {
    expect(TikumMotion.press, const Duration(milliseconds: 100));
    expect(TikumMotion.short, const Duration(milliseconds: 150));
    expect(TikumMotion.medium, const Duration(milliseconds: 250));
    expect(TikumMotion.long, const Duration(milliseconds: 350));
    expect(TikumMotion.signature, const Duration(milliseconds: 450));
    expect(TikumMotion.enter, const Cubic(0.05, 0.7, 0.1, 1.0));
    expect(TikumMotion.exit, const Cubic(0.3, 0.0, 0.8, 0.15));
    expect(TikumMotion.standard, const Cubic(0.2, 0.0, 0.0, 1.0));
  });

  testWidgets('full motion keeps the durations', (tester) async {
    final ctx = await _context(tester, reduced: false);

    expect(TikumMotion.reduced(ctx), isFalse);
    expect(
      TikumMotion.of(ctx, TikumMotion.medium),
      const Duration(milliseconds: 250),
    );
    expect(
      TikumMotion.exitOf(ctx, TikumMotion.medium),
      const Duration(milliseconds: 175),
    );
    expect(
      TikumMotion.fadeOf(ctx, TikumMotion.long),
      const Duration(milliseconds: 350),
    );
  });

  testWidgets('reduced motion drops spatial motion and caps fades', (
    tester,
  ) async {
    final ctx = await _context(tester, reduced: true);

    expect(TikumMotion.reduced(ctx), isTrue);
    expect(TikumMotion.of(ctx, TikumMotion.medium), Duration.zero);
    expect(TikumMotion.exitOf(ctx, TikumMotion.medium), Duration.zero);
    expect(
      TikumMotion.fadeOf(ctx, TikumMotion.long),
      const Duration(milliseconds: 100),
    );
    expect(
      TikumMotion.fadeOf(ctx, TikumMotion.press),
      const Duration(milliseconds: 100),
    );
  });
}
