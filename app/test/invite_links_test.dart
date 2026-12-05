import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/router.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/features/auth/auth_state.dart';

import 'test_app.dart';

void main() {
  test('an invite deep link opened signed out comes back after login', () {
    final login = authRedirect(
      const AuthState(),
      Uri.parse('https://api.example.ts.net/s/s17'),
    );
    expect(login, '/login?from=%2Fs%2Fs17');
    expect(
      authRedirect(const AuthState(signedIn: true), Uri.parse(login!)),
      '/s/s17',
    );
  });

  testWidgets('/s/<id> opens the session, and its host can cancel it', (
    tester,
  ) async {
    await pumpTikumApp(tester);
    GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/s/s19');
    await tester.pumpAndSettle();

    expect(find.text('Your session'), findsOneWidget);
    expect(find.text('Coffee Cupping'), findsWidgets);

    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is TikumIcon && w.icon == TikumIcons.more,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Add to calendar'), findsOneWidget);
    expect(find.text('Copy invite link'), findsOneWidget);

    // s19 is a normal upcoming session: the only Cancel is in the sheet.
    await tester.tap(find.text('Cancel session'));
    await tester.pumpAndSettle();
    expect(find.text('Cancel Coffee Cupping?'), findsOneWidget);
  });
}
