import {
  acceptsMessagesFrom,
  canSeeFriends,
  Profile,
  usernameCandidates,
} from './profile.js';

const ID = '0c7f1a2b-3c4d-4e5f-8a9b-0c1d2e3f4a5b';
const PHOTO = `${ID}/5a1e7c2d-0b3f-4c8a-9d1e-2f3a4b5c6d7e.jpg`;

describe('Profile', () => {
  const profile = Profile.create(ID, {
    username: 'alvin',
    name: 'Alvin',
    homeDistrictCode: null,
    interestIds: [],
  });
  profile.update({ photoPath: PHOTO });

  it('stores an updated username lowercase', () => {
    profile.update({ username: 'AlvinW' });
    expect(profile.toState().username).toBe('alvinw');
  });

  it('returns no photo to delete when the patch keeps the photo or leaves it out', () => {
    expect(profile.update({ photoPath: PHOTO })).toBeNull();
    expect(profile.update({ messagePermission: 'friends' })).toBeNull();
  });
});

describe('acceptsMessagesFrom', () => {
  it('applies the message_permission table of chats.md', () => {
    const friend = { isFriend: true, blocked: false };
    const other = { isFriend: false, blocked: false };
    expect(acceptsMessagesFrom('everyone', friend)).toBe(true);
    expect(acceptsMessagesFrom('everyone', other)).toBe(true);
    expect(acceptsMessagesFrom('friends', friend)).toBe(true);
    expect(acceptsMessagesFrom('friends', other)).toBe(false);
    expect(acceptsMessagesFrom('nobody', friend)).toBe(false);
    expect(acceptsMessagesFrom('nobody', other)).toBe(false);
  });

  it('refuses a friend across a block', () => {
    expect(
      acceptsMessagesFrom('everyone', { isFriend: true, blocked: true }),
    ).toBe(false);
  });
});

describe('usernameCandidates', () => {
  it('adds 2, 3 and 4 digits, shortest first, and cuts the username to fit 30 characters', () => {
    const lowest = usernameCandidates('rinaputri', () => 0);
    expect(lowest).toEqual([
      ...Array<string>(5).fill('rinaputri10'),
      ...Array<string>(5).fill('rinaputri100'),
      ...Array<string>(5).fill('rinaputri1000'),
    ]);
    const highest = usernameCandidates('a'.repeat(30), () => 0.9999);
    expect(highest.slice(0, 1)).toEqual([`${'a'.repeat(28)}99`]);
    expect(highest.at(-1)).toBe(`${'a'.repeat(26)}9999`);
    expect(highest.every((c) => c.length === 30)).toBe(true);
  });
});

describe('canSeeFriends', () => {
  it('refuses a friend across a block', () => {
    expect(
      canSeeFriends('everyone', {
        isSelf: false,
        isFriend: true,
        blocked: true,
      }),
    ).toBe(false);
  });
});
