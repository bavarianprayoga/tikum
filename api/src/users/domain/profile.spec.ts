import {
  acceptsMessagesFrom,
  canSeeFriends,
  Profile,
  usernameCandidates,
} from './profile.js';

const ID = '0c7f1a2b-3c4d-4e5f-8a9b-0c1d2e3f4a5b';
const OLD = `${ID}/5a1e7c2d-0b3f-4c8a-9d1e-2f3a4b5c6d7e.jpg`;
const NEW = `${ID}/77aa0c2e-1b2c-4d3e-8f4a-5b6c7d8e9f0a.png`;

function withPhoto(photoPath: string | null): Profile {
  const profile = Profile.create(ID, {
    username: 'alvin',
    name: 'Alvin',
    homeDistrictCode: null,
    interestIds: [],
  });
  profile.update({ photoPath });
  return profile;
}

describe('Profile', () => {
  it('stores the username lowercase on create and update', () => {
    const profile = Profile.create(ID, {
      username: 'Alvin',
      name: 'Alvin',
      homeDistrictCode: null,
      interestIds: [],
    });
    expect(profile.toState().username).toBe('alvin');
    profile.update({ username: 'AlvinW' });
    expect(profile.toState().username).toBe('alvinw');
  });

  it('keeps omitted fields and clears a field set to null', () => {
    const profile = withPhoto(OLD);
    profile.update({ name: 'Alvin W.', photoPath: undefined });
    expect(profile.toState()).toMatchObject({
      name: 'Alvin W.',
      photoPath: OLD,
    });
    profile.update({ photoPath: null });
    expect(profile.toState().photoPath).toBeNull();
  });

  it.each([
    ['replaced', OLD, NEW, OLD],
    ['removed', OLD, null, OLD],
    ['unchanged', OLD, OLD, null],
    ['set for the first time', null, NEW, null],
  ])(
    'returns the photo to delete when it is %s',
    (_case, before, after, removed) => {
      expect(withPhoto(before).update({ photoPath: after })).toBe(removed);
    },
  );

  it('returns no photo to delete when the patch leaves the photo alone', () => {
    expect(withPhoto(OLD).update({ messagePermission: 'friends' })).toBeNull();
  });

  it('anonymises on delete with a username only a deleted profile may hold', () => {
    const profile = withPhoto(OLD);
    expect(profile.delete()).toBe(OLD);
    expect(profile.toState()).toMatchObject({
      username: 'deleted-0c7f1a2b3c4d',
      name: 'Deleted user',
      photoPath: null,
    });
    expect(profile.toState().username).not.toMatch(
      /^[a-z0-9][a-z0-9._]{2,29}$/,
    );
    expect(withPhoto(null).delete()).toBeNull();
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

  it('refuses across a block whatever the permission', () => {
    for (const permission of ['everyone', 'friends', 'nobody'] as const)
      for (const isFriend of [true, false])
        expect(
          acceptsMessagesFrom(permission, { isFriend, blocked: true }),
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
  const viewer = (isFriend: boolean, blocked = false) => ({
    isSelf: false,
    isFriend,
    blocked,
  });

  it('applies friends_visibility: everyone, friends only, or nobody', () => {
    expect(canSeeFriends('everyone', viewer(false))).toBe(true);
    expect(canSeeFriends('friends', viewer(true))).toBe(true);
    expect(canSeeFriends('friends', viewer(false))).toBe(false);
    expect(canSeeFriends('nobody', viewer(true))).toBe(false);
  });

  it('always shows users their own list, and never across a block', () => {
    for (const visibility of ['everyone', 'friends', 'nobody'] as const) {
      expect(
        canSeeFriends(visibility, {
          isSelf: true,
          isFriend: false,
          blocked: false,
        }),
      ).toBe(true);
      expect(canSeeFriends(visibility, viewer(true, true))).toBe(false);
    }
  });

  it('defaults new profiles to friends only', () => {
    const profile = Profile.create(ID, {
      username: 'alvin',
      name: 'Alvin',
      homeDistrictCode: null,
      interestIds: [],
    });
    expect(profile.toState().friendsVisibility).toBe('friends');
    profile.update({ friendsVisibility: 'nobody' });
    expect(profile.toState().friendsVisibility).toBe('nobody');
  });
});
