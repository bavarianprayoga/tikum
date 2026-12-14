import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/models/models.dart';
import 'package:tikum/features/notifications/notifications_screen.dart';

// app-structure.md § Host session view: Mark attendance on a confirmed or
// finished session, from the start until 48 hours after the end. The
// attendance reminder at the end opens it only then.

final _end = DateTime.parse('2025-11-15T21:00:00+07:00');

TikumNotification _reminder({String status = 'finished', String? sentAt}) =>
    TikumNotification.fromJson({
      'id': 'n-attendance',
      'type': 'session_reminder',
      'tab': 'sessions',
      'content': 'Mark who came to Badminton Doubles.',
      'is_read': false,
      'sent_at': sentAt ?? '2025-11-15T21:00:00+07:00',
      'session': {
        'id': 's-1',
        'name': 'Badminton Doubles',
        'status': status,
        'start_time': '2025-11-15T19:00:00+07:00',
        'end_time': '2025-11-15T21:00:00+07:00',
      },
    });

void main() {
  test('the attendance window runs from the start until 48 hours after '
      'the end, for a confirmed or finished session', () {
    final start = DateTime.parse('2025-11-15T19:00:00+07:00');
    bool open(String status, DateTime now) =>
        attendanceOpen(status: status, start: start, end: _end, now: now);

    expect(open('confirmed', start), isTrue);
    expect(open('finished', _end.add(const Duration(hours: 48))), isTrue);
    expect(
      open('finished', _end.add(const Duration(hours: 48, minutes: 1))),
      isFalse,
    );
    expect(
      open('confirmed', start.subtract(const Duration(minutes: 1))),
      isFalse,
    );
    expect(open('cancelled', _end), isFalse);
    expect(open('open', start), isFalse);
  });

  test('the attendance reminder opens Mark attendance within the window', () {
    expect(
      notificationSessionLocation(
        _reminder(),
        _end.add(const Duration(hours: 2)),
      ),
      '/session/s-1/attendance',
    );
  });

  test('an attendance reminder tapped after the window opens the session', () {
    expect(
      notificationSessionLocation(
        _reminder(),
        _end.add(const Duration(days: 7)),
      ),
      '/session/s-1',
    );
  });

  test('so does one for a session that was cancelled meanwhile', () {
    expect(
      notificationSessionLocation(
        _reminder(status: 'cancelled'),
        _end.add(const Duration(hours: 2)),
      ),
      '/session/s-1',
    );
  });

  test('a reminder before the start opens the session', () {
    expect(
      notificationSessionLocation(
        _reminder(status: 'confirmed', sentAt: '2025-11-15T18:30:00+07:00'),
        _end.add(const Duration(hours: 2)),
      ),
      '/session/s-1',
    );
  });
}
