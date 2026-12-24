import { Session, type SessionState } from '../../sessions/domain/session.js';
import { JoinRequest, type JoinRequestStatus } from './join-request.js';
import { Participation } from './participation.js';

const HOUR = 60 * 60 * 1000;
const NOW = new Date('2026-11-14T12:00:00.000Z');
const at = (hours: number) => new Date(NOW.getTime() + hours * HOUR);
const SESSION = '5d0b7a6e-62a9-4b0e-9a0f-0c2b8f1e9d11';
const HOST = '6f1c2b6e-1d7e-4a1c-9a43-1f3f6f1b2a10';
const USER = '0a3e6c2d-7b1f-4f0e-8d5c-2b9a4e7f1c33';

/** An `open` session starting in 2 days, 500000 split with a minimum of 5. */
function session(overrides: Partial<SessionState> = {}): Session {
  return Session.fromPersistence({
    id: SESSION,
    hostId: HOST,
    status: 'open',
    cancelReason: null,
    joinedCount: 6,
    leftSinceDeadline: 0,
    deadlineOutcome: null,
    name: 'Badminton Doubles',
    description: null,
    categoryId: 1,
    customCategory: null,
    coverPhotoPath: null,
    startTime: at(48),
    endTime: at(50),
    confirmationDeadline: at(24),
    placeId: 'ChIJexample',
    placeName: 'GOR Bintaro',
    address: 'Jl. Bintaro Utama 3A',
    location: { lat: -6.2722, lng: 106.7183 },
    locationNote: null,
    areaId: 46,
    feeType: 'split_total',
    feeAmount: 500000,
    minParticipants: 5,
    maxParticipants: 10,
    reservedSlots: 0,
    privacy: 'request',
    autoCancel: false,
    ...overrides,
  });
}

const joined = (): Participation =>
  Participation.fromPersistence({
    sessionId: SESSION,
    userId: USER,
    status: 'joined',
    joinedAt: at(-24),
    leftAt: null,
    attended: null,
  });

const request = (status: JoinRequestStatus): JoinRequest =>
  JoinRequest.fromPersistence({
    sessionId: SESSION,
    userId: USER,
    status,
    requestedAt: at(-24),
  });

const codeOf = (run: () => unknown) => {
  try {
    run();
  } catch (error) {
    return (error as { code: string }).code;
  }
  return null;
};

describe('JoinRequest', () => {
  it('approves and rejects pending requests only, approving under the session checks', () => {
    for (const status of ['rejected', 'expired'] as const) {
      expect(codeOf(() => request(status).approve(session(), NOW))).toBe(
        'REQUEST_NOT_PENDING',
      );
      expect(codeOf(() => request(status).reject())).toBe(
        'REQUEST_NOT_PENDING',
      );
    }

    const full = session({ joinedCount: 10 });
    expect(codeOf(() => request('pending').approve(full, NOW))).toBe(
      'SESSION_FULL',
    );
    expect(full.toState().joinedCount).toBe(10);
    expect(
      codeOf(() =>
        request('pending').approve(
          session({ confirmationDeadline: at(-1) }),
          NOW,
        ),
      ),
    ).toBe('DEADLINE_PASSED');

    const open = session({ joinedCount: 9 });
    expect(request('pending').approve(open, NOW).toState()).toEqual({
      sessionId: SESSION,
      userId: USER,
      status: 'joined',
      joinedAt: NOW,
      leftAt: null,
      attended: null,
    });
    expect(open.toState().joinedCount).toBe(10);

    const rejected = request('pending');
    rejected.reject();
    expect(rejected.status).toBe('rejected');
  });
});

describe('Participation', () => {
  it('leaves with a reason, before the start', () => {
    const open = session({ joinedCount: 6 });
    const early = joined();
    expect(early.leave(open, NOW, 'Misclick')).toBe(true);
    expect(early.toState()).toMatchObject({ status: 'left', leftAt: NOW });
    expect(open.toState().joinedCount).toBe(5);
    // After the deadline too, until the start. The attendance is the host's to mark.
    const late = joined();
    const decided = session({ joinedCount: 5, confirmationDeadline: at(-1) });
    expect(late.leave(decided, NOW, 'Got sick')).toBe(false);
    expect(late.toState()).toMatchObject({
      status: 'left',
      leftAt: NOW,
      attended: null,
    });
    expect(decided.toState().leftSinceDeadline).toBe(1);

    const staying = joined();
    expect(codeOf(() => staying.leave(session(), NOW, undefined))).toBe(
      'VALIDATION_FAILED',
    );
    expect(
      codeOf(() =>
        staying.leave(
          session({ startTime: at(-1), endTime: at(1) }),
          NOW,
          'Late',
        ),
      ),
    ).toBe('SESSION_NOT_JOINABLE');
    expect(staying.toState().status).toBe('joined');
  });

  it('leaves for a deleted account after the deadline too, without an absence', () => {
    const late = session({ joinedCount: 6, confirmationDeadline: at(-1) });
    const deleted = joined();
    expect(deleted.leaveDeletedAccount(late)).toBe(true);
    // Not an absence, nor counted at the deadline: a suspension ends.
    expect(deleted.toState()).toMatchObject({ status: 'left', leftAt: null });
    expect(late.toState()).toMatchObject({
      joinedCount: 5,
      leftSinceDeadline: 0,
    });
  });
});
