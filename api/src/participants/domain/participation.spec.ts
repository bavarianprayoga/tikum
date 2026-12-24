import { Session, type SessionState } from '../../sessions/domain/session.js';
import {
  Participation,
  type ParticipationState,
  type ParticipationStatus,
} from './participation.js';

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

function stored(
  status: ParticipationStatus,
  overrides: Partial<ParticipationState> = {},
): Participation {
  return Participation.fromPersistence({
    sessionId: SESSION,
    userId: USER,
    status,
    joinedAt: status === 'joined' ? at(-24) : null,
    requestedAt: status === 'pending' ? at(-24) : null,
    leftAt: null,
    attended: null,
    ...overrides,
  });
}

const codeOf = (run: () => unknown) => {
  try {
    run();
  } catch (error) {
    return (error as { code: string }).code;
  }
  return null;
};

describe('Participation', () => {
  it('stamps a request, and a request made again moves to the back of the list', () => {
    expect(
      Participation.create(SESSION, USER, 'pending', NOW).toState(),
    ).toMatchObject({ status: 'pending', joinedAt: null, requestedAt: NOW });
    expect(
      Participation.create(SESSION, USER, 'joined', NOW).toState(),
    ).toMatchObject({ status: 'joined', joinedAt: NOW, requestedAt: null });

    const left = stored('left', { joinedAt: at(-48), requestedAt: at(-72) });
    left.rejoin('pending', NOW);
    expect(left.toState()).toMatchObject({
      status: 'pending',
      joinedAt: null,
      requestedAt: NOW,
    });

    const rejected = stored('rejected', { requestedAt: at(-72) });
    rejected.rejoin('joined', NOW);
    expect(rejected.toState()).toMatchObject({
      status: 'joined',
      joinedAt: NOW,
    });
  });

  it('joins on an accepted invitation from any status but joined', () => {
    for (const status of ['pending', 'left', 'rejected', 'expired'] as const) {
      const participation = stored(status);
      expect(participation.acceptInvitation(NOW)).toBe(true);
      expect(participation.toState()).toMatchObject({
        status: 'joined',
        joinedAt: NOW,
      });
    }
    const joined = stored('joined');
    expect(joined.acceptInvitation(NOW)).toBe(false);
    expect(joined.toState().joinedAt).toEqual(at(-24));
  });

  it('approves and rejects pending requests only, approving under the session checks', () => {
    for (const status of ['joined', 'left', 'rejected', 'expired'] as const) {
      expect(codeOf(() => stored(status).approve(session(), NOW))).toBe(
        'REQUEST_NOT_PENDING',
      );
      expect(codeOf(() => stored(status).reject())).toBe('REQUEST_NOT_PENDING');
    }

    const full = stored('pending');
    expect(codeOf(() => full.approve(session({ joinedCount: 10 }), NOW))).toBe(
      'SESSION_FULL',
    );
    expect(full.status).toBe('pending');
    expect(
      codeOf(() =>
        stored('pending').approve(
          session({ confirmationDeadline: at(-1) }),
          NOW,
        ),
      ),
    ).toBe('DEADLINE_PASSED');

    const open = session({ joinedCount: 9 });
    const approved = stored('pending');
    approved.approve(open, NOW);
    expect(approved.toState()).toMatchObject({
      status: 'joined',
      joinedAt: NOW,
    });
    expect(open.toState().joinedCount).toBe(10);

    const rejected = stored('pending');
    rejected.reject();
    expect(rejected.status).toBe('rejected');
  });

  it('leaves when joined with a reason, withdraws when pending and changes nothing otherwise', () => {
    const open = session({ joinedCount: 6 });
    const joined = stored('joined');
    expect(joined.leave(open, NOW, 'Misclick')).toEqual({
      change: 'left',
      priceRose: true,
    });
    expect(joined.toState()).toMatchObject({ status: 'left', leftAt: NOW });
    expect(open.toState().joinedCount).toBe(5);
    // After the deadline too, until the start. The attendance is the host's to mark.
    const late = stored('joined');
    const decided = session({ joinedCount: 5, confirmationDeadline: at(-1) });
    expect(late.leave(decided, NOW, 'Got sick')).toEqual({
      change: 'left',
      priceRose: false,
    });
    expect(late.toState()).toMatchObject({
      status: 'left',
      leftAt: NOW,
      attended: null,
    });
    expect(decided.toState().leftSinceDeadline).toBe(1);

    const staying = stored('joined');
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
    expect(staying.status).toBe('joined');

    expect(stored('pending').leave(session(), NOW, undefined)).toEqual({
      change: 'withdrawn',
    });
    for (const status of ['left', 'rejected', 'expired'] as const)
      expect(stored(status).leave(session(), NOW, undefined)).toEqual({
        change: null,
      });
  });

  it('leaves for a deleted account after the deadline too, a pending request included', () => {
    const late = session({ joinedCount: 6, confirmationDeadline: at(-1) });
    const joined = stored('joined');
    expect(joined.leaveDeletedAccount(late)).toEqual({
      change: 'left',
      priceRose: true,
    });
    // Not an absence, nor counted at the deadline: a suspension ends.
    expect(joined.toState()).toMatchObject({ status: 'left', leftAt: null });
    expect(late.toState()).toMatchObject({
      joinedCount: 5,
      leftSinceDeadline: 0,
    });

    const pending = stored('pending');
    expect(pending.leaveDeletedAccount(late)).toEqual({ change: 'withdrawn' });
    expect(pending.status).toBe('left');
    expect(late.toState().joinedCount).toBe(5);

    for (const status of ['left', 'rejected', 'expired'] as const)
      expect(stored(status).leaveDeletedAccount(late)).toEqual({
        change: null,
      });
  });
});
