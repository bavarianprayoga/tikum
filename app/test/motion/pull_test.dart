import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/pull_to_refresh.dart';

void main() {
  testWidgets('reduced motion closes immediately even on refresh error', (
    tester,
  ) async {
    final gate = Completer<void>.sync();
    await tester.pumpWidget(
      MaterialApp(
        theme: tikumTheme(),
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: TikumPullToRefresh(
              onRefresh: () => gate.future,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [Text('top')],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.drag(find.byType(ListView), const Offset(0, 200));
    await tester.pump();
    expect(tester.getTopLeft(find.text('top')).dy, 56);
    expect(find.bySemanticsLabel('Refreshing'), findsOneWidget);
    gate.completeError(StateError('offline'));
    await tester.pump();
    expect(tester.getTopLeft(find.text('top')).dy, 0);
  });

  testWidgets('giving a pull back disarms it before scrolling', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: tikumTheme(),
        home: Scaffold(
          body: TikumPullToRefresh(
            onRefresh: () async {
              calls++;
            },
            child: ListView(children: [Text('top'), SizedBox(height: 1200)]),
          ),
        ),
      ),
    );
    final drag = await tester.startGesture(const Offset(100, 100));
    await drag.moveBy(const Offset(0, 30));
    await tester.pump();
    await drag.moveBy(const Offset(0, 140));
    await tester.pump();
    await drag.moveBy(const Offset(0, -90));
    await tester.pump();
    expect(tester.getTopLeft(find.text('top')).dy, greaterThan(0));
    await drag.up();
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(tester.getTopLeft(find.text('top')).dy, 0);
  });
  testWidgets('pull reveals a fixed ring and holds the list until completion', (
    tester,
  ) async {
    final gate = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        theme: tikumTheme(),
        home: Scaffold(
          body: TikumPullToRefresh(
            onRefresh: () => gate.future,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [Text('row')],
            ),
          ),
        ),
      ),
    );
    final drag = await tester.startGesture(const Offset(100, 100));
    await drag.moveBy(const Offset(0, 30));
    await tester.pump();
    await drag.moveBy(const Offset(0, 150));
    await tester.pump();
    expect(tester.getTopLeft(find.byType(CircularProgressIndicator)).dy, 17);
    expect(tester.getTopLeft(find.text('row')).dy, greaterThan(56));
    await drag.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getTopLeft(find.text('row')).dy, 56);
    gate.complete();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('row')).dy, 0);
  });
}
