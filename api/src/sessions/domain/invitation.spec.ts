import { Session, type SessionState } from './session.js';
import { Invitation, type InvitationStatus } from './invitation.js';

const HOUR = 60 * 60 * 1000;
const NOW = new Date('2026-11-14T12:00:00.000Z');
const at = (hours: number) => new Date(NOW.getTime() + hours * HOUR);
const SESSION = '5d0b7a6e-62a9-4b0e-9a0f-0c2b8f1e9d11';

/** An `open` session starting in 2 days with free spots. */
function session(overrides: Partial<SessionState> = {}): Session {
  return Session.fromPersistence({
    id: SESSION,
    hostId: '6f1c2b6e-1d7e-4a1c-9a43-1f3f6f1b2a10',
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

const invitation = (status: InvitationStatus) =>
  Invitation.fromPersistence({
    id: 'a7d4c1e2-3b5f-4e6a-9c8d-1f2e3a4b5c6d',
    sessionId: SESSION,
    userId: '0a3e6c2d-7b1f-4f0e-8d5c-2b9a4e7f1c33',
    source: 'friend',
    status,
    sentAt: at(-24),
  });

/** The response and the status after it, or the error code. */
function respond(
  from: InvitationStatus,
  to: InvitationStatus,
  on: Session = session(),
  hasOtherPending = false,
) {
  const subject = invitation(from);
  try {
    return [subject.respond(to, on, NOW, hasOtherPending), subject.status];
  } catch (error) {
    return (error as { code: string }).code;
  }
}

describe('Invitation', () => {
  it('follows the transition table', () => {
    expect(respond('pending', 'accepted')).toEqual(['accepted', 'accepted']);
    expect(respond('pending', 'declined')).toEqual(['declined', 'declined']);
    expect(respond('declined', 'accepted')).toEqual(['accepted', 'accepted']);
    expect(respond('declined', 'pending')).toEqual(['restored', 'pending']);
    for (const status of [
      'pending',
      'accepted',
      'declined',
      'expired',
    ] as const)
      expect(respond(status, status)).toEqual(['unchanged', status]);

    for (const [from, to] of [
      ['pending', 'expired'],
      ['accepted', 'declined'],
      ['accepted', 'pending'],
      ['declined', 'expired'],
      ['expired', 'accepted'],
      ['expired', 'pending'],
    ] as const)
      expect(respond(from, to)).toBe('INVALID_TRANSITION');
  });

  it('expires instead of accepting or restoring when the session takes nobody new', () => {
    const closed = [
      session({ joinedCount: 10 }),
      session({ confirmationDeadline: at(-1) }),
      session({ status: 'cancelled', cancelReason: 'Rain' }),
    ];
    for (const on of closed) {
      expect(respond('pending', 'accepted', on)).toEqual([
        'expired',
        'expired',
      ]);
      expect(respond('declined', 'accepted', on)).toEqual([
        'expired',
        'expired',
      ]);
      expect(respond('declined', 'pending', on)).toEqual([
        'expired',
        'expired',
      ]);
      // Declining needs no free spot.
      expect(respond('pending', 'declined', on)).toEqual([
        'declined',
        'declined',
      ]);
    }
  });

  it('leaves a declined invitation as it is when the host already re-invited', () => {
    expect(respond('declined', 'pending', session(), true)).toEqual([
      'unchanged',
      'declined',
    ]);
  });
});
