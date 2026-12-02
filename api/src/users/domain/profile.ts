import { DomainError } from '../../common/domain-error.js';

export type TextSize = 'small' | 'default' | 'large' | 'extra_large';
export type Theme = 'dark' | 'light' | 'system';
export type MessagePermission = 'everyone' | 'friends' | 'nobody';

export interface ProfileState {
  id: string;
  username: string;
  name: string;
  photoPath: string | null;
  homeDistrictCode: string | null;
  textSize: TextSize;
  theme: Theme;
  messagePermission: MessagePermission;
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

export class UsernameTaken extends DomainError {
  constructor() {
    super(409, 'USERNAME_TAKEN', 'The username is already in use');
  }
}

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
      textSize: 'default',
      theme: 'dark',
      messagePermission: 'everyone',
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
