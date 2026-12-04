import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/api/push.dart';

void main() {
  group('pushRoute', () {
    test('a message opens its chat', () {
      expect(
        pushRoute({'type': 'message', 'chat_room_id': 'r1', 'message_id': 'm'}),
        '/chat/r1',
      );
      expect(pushRoute({'type': 'message'}), isNull);
    });

    test('friend pushes open the Friends tab of Notifications', () {
      expect(
        pushRoute({'type': 'friend_request', 'user_id': 'u1'}),
        '/notifications?tab=friends',
      );
      expect(
        pushRoute({'type': 'friend_accepted'}),
        '/notifications?tab=friends',
      );
    });

    test('anything else with a session_id opens the session', () {
      expect(
        pushRoute({'type': 'request_approved', 'session_id': 's1'}),
        '/session/s1',
      );
      expect(
        pushRoute({'type': 'reminder_start', 'session_id': 's2'}),
        '/session/s2',
      );
      expect(pushRoute({'type': 'system'}), isNull);
      expect(pushRoute({}), isNull);
    });
  });

  test('no push service on sample data and in tests', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(pushServiceProvider), isNull);
  });
}
