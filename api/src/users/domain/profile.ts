import { DomainError } from '../../common/domain-error.js';

export type MessagePermission = 'everyone' | 'friends' | 'nobody';

/** Who may open the user's friends list (social.md § GET /users/{id}/friends). */
export type FriendsVisibility = MessagePermission;

/** Who may see the user's online status and last seen (me.md § Last seen). */
export type LastSeenVisibility = MessagePermission;

export interface ProfileState {
  id: string;
  username: string;
  name: string;
  photoPath: string | null;
  homeDistrictCode: string | null;
  messagePermission: MessagePermission;
  friendsVisibility: FriendsVisibility;
  lastSeenVisibility: LastSeenVisibility;
  interestIds: number[];
}

export type NewProfile = Pick<
  ProfileState,
  'username' | 'name' | 'homeDistrictCode' | 'interestIds'
>;

/** A partial update: omitted fields stay, `null` clears a nullable one. */
export type ProfilePatch = Partial<Omit<ProfileState, 'id'>>;

export class ProfileExists extends DomainError {
  constructor() {
    super(409, 'PROFILE_EXISTS', 'The profile already exists');
  }
}

export class ProfileNotFound extends DomainError {
  constructor() {
    super(404, 'PROFILE_NOT_FOUND', 'Create the profile with POST /me first');
  }
}

/** Another user's profile that doesn't exist, is deleted, or whose user blocked the caller (social.md § GET /users/{id}). */
export class UserNotFound extends DomainError {
  constructor() {
    super(404, 'NOT_FOUND', 'User not found');
  }
}

/**
 * `409 USERNAME_TAKEN`. `POST /me` adds `suggestion`, a free username to
 * offer instead, or `null` when none of [usernameCandidates] was free
 * (me.md § POST /me).
 */
export class UsernameTaken extends DomainError {
  constructor(suggestion?: string | null) {
    super(
      409,
      'USERNAME_TAKEN',
      'The username is already in use',
      suggestion === undefined ? {} : { suggestion },
    );
  }
}

/**
 * The usernames `POST /me` checks for its suggestion (me.md § POST /me):
 * [username] with 2, 3 and 4 random digits, five of each, shortest first.
 * The username is cut so each candidate fits the 30-character limit.
 */
export function usernameCandidates(
  username: string,
  random: () => number = Math.random,
): string[] {
  const candidates: string[] = [];
  for (const digits of [2, 3, 4]) {
    const base = username.slice(0, 30 - digits);
    const lowest = 10 ** (digits - 1);
    for (let i = 0; i < 5; i++)
      candidates.push(`${base}${lowest + Math.floor(random() * 9 * lowest)}`);
  }
  return candidates;
}

/**
 * What an email address signs in with (me.md § POST /accounts/lookup):
 * `none` without a confirmed account, `password` when the account has a
 * password, `google` when it only has Google.
 */
export type AccountKind = 'none' | 'password' | 'google';

/** How the sender of a new direct chat relates to its recipient. */
export interface MessageSender {
  isFriend: boolean;
  /** A block in either direction. */
  blocked: boolean;
}

/**
 * Whether a user with `permission` accepts a new direct chat from `sender`
 * (chats.md § Message requests): `everyone` from anyone, `friends` from
 * friends only, `nobody` from no one. A block either way always refuses.
 * Non-friends whom `everyone` accepts start a message request.
 */
export function acceptsMessagesFrom(
  permission: MessagePermission,
  sender: MessageSender,
): boolean {
  if (sender.blocked) return false;
  switch (permission) {
    case 'everyone':
      return true;
    case 'friends':
      return sender.isFriend;
    case 'nobody':
      return false;
  }
}

/** `GET /users/{id}/friends` when `canSeeFriends` says no. */
export class FriendsHidden extends DomainError {
  constructor() {
    super(403, 'FRIENDS_HIDDEN', "This user's friends list is hidden");
  }
}

/**
 * Whether `viewer` may open the friends list of a user with `visibility`
 * (social.md § GET /users/{id}/friends): always their own; otherwise the
 * audience table of `message_permission`, so `friends` means friends only
 * and a block either way always hides it.
 */
export function canSeeFriends(
  visibility: FriendsVisibility,
  viewer: MessageSender & { isSelf: boolean },
): boolean {
  return viewer.isSelf || acceptsMessagesFrom(visibility, viewer);
}

/** Pengguna in the class diagram (docs/backend/architecture.md § Domain model). */
export class Profile {
  private constructor(private readonly state: ProfileState) {}

  static fromPersistence(state: ProfileState): Profile {
    return new Profile(state);
  }

  /** A new profile with the onboarding defaults (docs/backend/api/me.md § POST /me). */
  static create(id: string, fields: NewProfile): Profile {
    return new Profile({
      id,
      username: fields.username.toLowerCase(),
      name: fields.name,
      photoPath: null,
      homeDistrictCode: fields.homeDistrictCode,
      messagePermission: 'everyone',
      friendsVisibility: 'friends',
      lastSeenVisibility: 'everyone',
      interestIds: fields.interestIds,
    });
  }

  get id(): string {
    return this.state.id;
  }

  /** The state to persist. */
  toState(): Readonly<ProfileState> {
    return this.state;
  }

  /**
   * Applies `patch` and returns the photo it replaced or removed, which the
   * caller deletes from Storage after the commit, or `null`.
   */
  update(patch: ProfilePatch): string | null {
    const previousPhoto = this.state.photoPath;
    Object.assign(
      this.state,
      Object.fromEntries(
        Object.entries(patch).filter(([, value]) => value !== undefined),
      ),
    );
    if (patch.username !== undefined)
      this.state.username = patch.username.toLowerCase();
    return previousPhoto !== null && previousPhoto !== this.state.photoPath
      ? previousPhoto
      : null;
  }

  /**
   * Anonymises the profile for `DELETE /me` (me.md): the row stays, because
   * messages and past sessions reference it. The username's short id is the
   * first 12 hex digits of the user id. Returns the photo to delete from
   * Storage after the commit, or `null`.
   */
  delete(): string | null {
    const photo = this.state.photoPath;
    this.state.username = `deleted-${this.state.id.replaceAll('-', '').slice(0, 12)}`;
    this.state.name = 'Deleted user';
    this.state.photoPath = null;
    this.state.interestIds = [];
    return photo;
  }
}
