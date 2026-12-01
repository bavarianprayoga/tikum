import {
  AlreadyFriends,
  Friendship,
  FriendshipNotFound,
  RequestNotPending,
  type FriendshipStatus,
} from './friendship.js';

const REQUESTER = '6f1c2b6e-1d7e-4a1c-9a43-1f3f6f1b2a10';
const ADDRESSEE = '0a3e6c2d-7b1f-4f0e-8d5c-2b9a4e7f1c33';
const STRANGER = '1b4f7d3e-8c2a-4a1f-9e6d-3c0b5f8a2d44';

const friendship = (status: FriendshipStatus) =>
  Friendship.fromPersistence({
    id: 'a3b1c2d4-5e6f-4a7b-8c9d-0e1f2a3b4c5d',
    requesterId: REQUESTER,
    addresseeId: ADDRESSEE,
    status,
    createdAt: new Date('2026-11-13T10:00:00.000Z'),
  });

describe('Friendship', () => {
  it('is incoming for the addressee and outgoing for the requester, also once accepted', () => {
    const accepted = friendship('accepted');
    expect(accepted.direction(ADDRESSEE)).toBe('incoming');
    expect(accepted.direction(REQUESTER)).toBe('outgoing');
  });

  describe('accept', () => {
    it('lets the addressee accept a pending request', () => {
      const f = friendship('pending');
      f.accept(ADDRESSEE);
      expect(f.status).toBe('accepted');
    });

    it('hides the request from anyone but the addressee', () => {
      expect(() => friendship('pending').accept(REQUESTER)).toThrow(
        FriendshipNotFound,
      );
      expect(() => friendship('pending').accept(STRANGER)).toThrow(
        FriendshipNotFound,
      );
    });

    it('refuses a request that is no longer pending', () => {
      expect(() => friendship('accepted').accept(ADDRESSEE)).toThrow(
        RequestNotPending,
      );
    });
  });

  describe('requestBy', () => {
    it('leaves the requester’s repeated request unchanged', () => {
      const f = friendship('pending');
      expect(f.requestBy(REQUESTER)).toBe('unchanged');
      expect(f.status).toBe('pending');
    });

    it('accepts the other user’s request when the addressee asks back', () => {
      const f = friendship('pending');
      expect(f.requestBy(ADDRESSEE)).toBe('accepted');
      expect(f.status).toBe('accepted');
    });

    it('refuses a request between friends', () => {
      expect(() => friendship('accepted').requestBy(REQUESTER)).toThrow(
        AlreadyFriends,
      );
      expect(() => friendship('accepted').requestBy(ADDRESSEE)).toThrow(
        AlreadyFriends,
      );
    });
  });
});
