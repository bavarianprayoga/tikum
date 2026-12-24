// Basis path tests (white-box) for the app's session rules and fee labels.
//
// Each test name starts with the ID of the independent path it runs, as
// listed in the white-box test plan. Paths that existing tests already run
// (AR-1, AF-1, AF-3, AF-4, AS-1, AS-4) are not repeated here.
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/format.dart';
import 'package:tikum/core/models/models.dart';

/// "Now" for every session below, so the time-based rules do not depend on
/// the real clock.
const _now = '2025-11-14T12:00:00Z';

/// An open, upcoming split_total session that the caller has not joined:
/// starts in two days, deadline one hour before, 3 of 10 spots taken.
Session _session([Json overrides = const {}]) => Session.fromJson({
  'id': 's-white-box',
  'host': {
    'id': 'u-host',
    'name': 'Raka Pratama',
    'username': 'raka',
    'attendance': {'attended_count': 18, 'recorded_count': 18},
    'hosted_count': 6,
  },
  'name': 'Badminton Doubles',
  'start_time': '2025-11-16T10:00:00Z',
  'end_time': '2025-11-16T12:00:00Z',
  'confirmation_deadline': '2025-11-16T09:00:00Z',
  'status': 'open',
  'created_at': '2025-11-10T00:00:00Z',
  'privacy': 'open',
  'fee_type': 'split_total',
  'fee_amount': 500000,
  'min_participants': 5,
  'max_participants': 10,
  'joined_count': 3,
  'reserved_slots': 0,
  'sample_now': _now,
  ...overrides,
});

void main() {
  group('white-box: Session.canJoin (AJ)', () {
    test('AJ-1 the host cannot join', () {
      expect(_session({'is_host': true}).canJoin, isFalse);
    });

    test('AJ-2 a joined participant cannot join again', () {
      expect(_session({'my_participation_status': 'joined'}).canJoin, isFalse);
    });

    test('AJ-3 a pending request cannot join again', () {
      expect(_session({'my_participation_status': 'pending'}).canJoin, isFalse);
    });

    test('AJ-4 a cancelled session cannot be joined', () {
      expect(_session({'status': 'cancelled'}).canJoin, isFalse);
    });

    test('AJ-5 an ended session cannot be joined', () {
      final ended = _session({
        'start_time': '2025-11-13T10:00:00Z',
        'end_time': '2025-11-13T12:00:00Z',
        'confirmation_deadline': '2025-11-13T09:00:00Z',
        'status': 'confirmed',
      });
      expect(ended.isEnded, isTrue);
      expect(ended.canJoin, isFalse);
    });

    test('AJ-6 a session past its deadline cannot be joined', () {
      final late = _session({'confirmation_deadline': '2025-11-14T11:00:00Z'});
      expect(late.isEnded, isFalse);
      expect(late.isPastDeadline, isTrue);
      expect(late.canJoin, isFalse);
    });

    test('AJ-7a a full session cannot be joined', () {
      expect(_session({'joined_count': 10}).canJoin, isFalse);
    });

    test('AJ-7b an open session with a free spot can be joined', () {
      expect(_session().canJoin, isTrue);
    });

    test('AJ-8a a rejected requester cannot join', () {
      expect(
        _session({'my_participation_status': 'rejected'}).canJoin,
        isFalse,
      );
    });

    test('AJ-8b a rejected requester with a pending invitation can join', () {
      final invited = _session({
        'my_participation_status': 'rejected',
        'my_invitation': {
          'id': 'inv-white-box',
          'session_id': 's-white-box',
          'source': 'friend',
          'status': 'pending',
          'sent_at': '2025-11-14T08:00:00Z',
        },
      });
      expect(invited.canJoin, isTrue);
    });
  });

  group('white-box: Session.canLeave (AL)', () {
    test('AL-1a a joined participant can leave before the start', () {
      expect(_session({'my_participation_status': 'joined'}).canLeave, isTrue);
    });

    test(
      'AL-1b a joined participant cannot leave once the session started',
      () {
        final started = _session({
          'my_participation_status': 'joined',
          'start_time': '2025-11-14T10:00:00Z',
          'end_time': '2025-11-14T14:00:00Z',
          'confirmation_deadline': '2025-11-14T09:00:00Z',
          'status': 'confirmed',
        });
        expect(started.isUpcoming, isFalse);
        expect(started.canLeave, isFalse);
      },
    );

    test('AL-2 a pending request can be withdrawn before the start', () {
      expect(_session({'my_participation_status': 'pending'}).canLeave, isTrue);
    });

    test('AL-3 someone who neither joined nor asked cannot leave', () {
      expect(_session().canLeave, isFalse);
    });
  });

  group('white-box: splitRange (AR)', () {
    test('AR-2 without the API range, divides by the maximum and minimum', () {
      expect(splitRange(_session()), (50000, 100000));
    });

    test('AR-3 a maximum of 0 gives a low end of 0', () {
      expect(splitRange(_session({'max_participants': 0})), (0, 100000));
    });

    test('AR-4 a minimum of 0 makes the high end equal the low end', () {
      expect(splitRange(_session({'min_participants': 0})), (50000, 50000));
    });
  });

  group('white-box: feeShort (AF)', () {
    test('AF-2 a split_total range with equal ends shows one amount', () {
      final fixed = _session({'min_participants': 10, 'max_participants': 10});
      expect(feeShort(fixed), 'Rp50k');
    });
  });

  group('white-box: currentSplitShare (AS)', () {
    test('AS-2 without the API value, divides by the people above minimum', () {
      expect(currentSplitShare(_session({'joined_count': 7})), 71429);
    });

    test(
      'AS-3 without the API value, divides by the minimum until reached',
      () {
        expect(currentSplitShare(_session()), 100000);
      },
    );

    test(
      'AS-5 with a joined count below the minimum, divides by the minimum',
      () {
        expect(currentSplitShare(_session(), joinedCount: 4), 100000);
      },
    );
  });
}
