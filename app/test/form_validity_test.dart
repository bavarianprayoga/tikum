import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/sessions/create_widgets.dart';

import 'test_app.dart';

Future<void> _open(WidgetTester tester, String path) async {
  await pumpTikumApp(tester);
  final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
  unawaited(router.push<bool>(path));
  await tester.pumpAndSettle();
}

Finder _input(String label) => find.descendant(
  of: find.widgetWithText(TikumTextField, label),
  matching: find.byType(TextField),
);

Future<void> _type(WidgetTester tester, String label, String value) async {
  await tester.ensureVisible(_input(label));
  await tester.enterText(_input(label), value);
  await tester.pumpAndSettle();
}

void _expectEnabled(WidgetTester tester, String label, bool enabled) {
  final button = tester.widget<TikumButton>(
    find.widgetWithText(TikumButton, label),
  );
  expect(button.onPressed, enabled ? isNotNull : isNull, reason: label);
}

void _expectError(String label, String message) {
  expect(
    find.descendant(
      of: find.widgetWithText(TikumTextField, label),
      matching: find.text(message),
    ),
    findsOneWidget,
  );
}

void main() {
  testWidgets('Create reveals only touched errors until a publish attempt', (
    tester,
  ) async {
    await _open(tester, '/create/new');
    _expectEnabled(tester, 'Create session', false);
    expect(find.text('Give your session a name'), findsNothing);
    await tester.tap(_input('Session name'));
    await tester.pumpAndSettle();
    _expectError('Session name', 'Give your session a name');
    expect(find.text('Add where the session happens'), findsNothing);
    await _type(tester, 'Session name', 'Badminton');
    expect(find.text('Give your session a name'), findsNothing);
    _expectEnabled(tester, 'Create session', false);
    await tester.tap(find.widgetWithText(TikumButton, 'Create session'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(SessionPickerField, 'Add where the session happens'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(
        SessionCategoryChips,
        'Choose a category so people can find it',
      ),
      findsOneWidget,
    );
    _expectEnabled(tester, 'Create session', false);
  });

  testWidgets('Create rechecks a complete form as fields change', (
    tester,
  ) async {
    await _open(tester, '/create/new?hostAgain=s1');
    _expectEnabled(tester, 'Create session', true);
    await _type(tester, 'Session name', '  ');
    _expectEnabled(tester, 'Create session', false);
    _expectError('Session name', 'Give your session a name');
    await _type(tester, 'Session name', 'Badminton');
    _expectEnabled(tester, 'Create session', true);
    await tester.ensureVisible(find.text('Others'));
    await tester.tap(find.text('Others'));
    await tester.pumpAndSettle();
    _expectEnabled(tester, 'Create session', false);
    expect(find.text('Name the activity, e.g. Camping'), findsNothing);
    await _type(tester, 'Activity', 'Camping');
    _expectEnabled(tester, 'Create session', true);
    await _type(tester, 'Min people', '10');
    await _type(tester, 'Max people', '5');
    _expectEnabled(tester, 'Create session', false);
    _expectError('Min people', "The minimum can't be more than the maximum.");
    await _type(tester, 'Max people', '12');
    _expectEnabled(tester, 'Create session', true);
  });

  testWidgets('Profile requires a name and a valid username', (tester) async {
    await _open(tester, '/profile/edit');
    _expectEnabled(tester, 'Save changes', true);
    await _type(tester, 'Name', ' ');
    _expectEnabled(tester, 'Save changes', false);
    _expectError('Name', nameRequiredMessage);
    await _type(tester, 'Username', '@');
    _expectError('Username', usernameRequiredMessage);
    await _type(tester, 'Name', 'Alvin');
    _expectEnabled(tester, 'Save changes', false);
    await _type(tester, 'Username', 'ab');
    _expectError('Username', invalidUsernameMessage);
    _expectEnabled(tester, 'Save changes', false);
    await _type(tester, 'Username', '@alvin');
    _expectEnabled(tester, 'Save changes', true);
  });

  testWidgets('Password needs a current password and a strong matching pair', (
    tester,
  ) async {
    await _open(tester, '/settings/password');
    _expectEnabled(tester, 'Update password', false);
    expect(find.text(wrongCurrentPasswordMessage), findsNothing);
    expect(find.text(weakPasswordMessage), findsNothing);
    await _type(tester, 'New password', 'abcdefgh');
    _expectError('New password', weakPasswordMessage);
    expect(find.text(passwordMismatchMessage), findsNothing);
    await tester.tap(find.text('Update password'));
    await tester.pumpAndSettle();
    _expectError('Current password', currentPasswordRequiredMessage);
    _expectError('Confirm new password', passwordMismatchMessage);
    await _type(tester, 'New password', 'newpass1');
    await _type(tester, 'Confirm new password', 'newpass1');
    _expectEnabled(tester, 'Update password', false);
    await _type(tester, 'Current password', 'oldpass1');
    _expectEnabled(tester, 'Update password', true);
    await _type(tester, 'New password', 'newpass2');
    _expectError('Confirm new password', passwordMismatchMessage);
    _expectEnabled(tester, 'Update password', false);
    await _type(tester, 'Confirm new password', 'newpass2');
    _expectEnabled(tester, 'Update password', true);
  });

  for (final (path, field, leading) in [
    ('/profile/edit', 'Name', 'Back'),
    ('/session/s19/edit', 'Session name', 'Close'),
  ]) {
    testWidgets('$path guards header and system back until discarded', (
      tester,
    ) async {
      await _open(tester, path);
      final discardTitle = path == '/profile/edit'
          ? 'Discard profile changes?'
          : 'Discard changes to Coffee Cupping?';
      final route = ModalRoute.of(tester.element(_input(field)))!;
      expect(route.popDisposition, RoutePopDisposition.pop);
      await _type(tester, field, 'Unsaved edit');
      expect(route.popDisposition, RoutePopDisposition.doNotPop);
      await tester.tap(find.bySemanticsLabel(leading));
      await tester.pumpAndSettle();
      expect(find.text(discardTitle), findsOneWidget);
      final discard = tester.widget<TikumButton>(
        find.widgetWithText(TikumButton, 'Discard'),
      );
      expect(discard.variant, TikumButtonVariant.secondaryDestructive);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text(discardTitle), findsNothing);
      expect(
        tester.widget<TextField>(_input(field)).controller!.text,
        'Unsaved edit',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(discardTitle), findsOneWidget);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(_input(field), findsNothing);
    });
  }

  testWidgets('Clearing a count is dirty, restoring it allows back', (
    tester,
  ) async {
    await _open(tester, '/session/s19/edit');
    await _type(tester, 'Min people', '');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    await _type(tester, 'Min people', '4');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Discard changes to Coffee Cupping?'), findsNothing);
    expect(_input('Min people'), findsNothing);
  });
}
