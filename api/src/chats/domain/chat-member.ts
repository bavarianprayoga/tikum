import { DomainError, ValidationFailed } from '../../common/domain-error.js';

/** Rooms a member can have pinned in their active list (chats.md § Pin and archive chats). */
export const MAX_PINNED_CHATS = 3;

export interface ChatMemberState {
  chatRoomId: string;
  userId: string;
  isMuted: boolean;
  lastReadAt: Date | null;
  /** Pinned to the top of the member's Messages; never with `archivedAt`. */
  pinnedAt: Date | null;
  /** Moved to the member's Archived section. */
  archivedAt: Date | null;
}

/** `PATCH is_pinned` and `is_archived_for_me`, each optional. */
export interface ChatOrganization {
  isPinned?: boolean;
  isArchivedForMe?: boolean;
}

/**
 * What pinning and archiving depend on beyond the member: whether the room
 * is one of their Messages (archived by them or not), and how many other
 * rooms of their active list they pinned.
 */
export interface OrganizationContext {
  inMessages: boolean;
  pinnedElsewhere: number;
}

export class PinLimit extends DomainError {
  constructor() {
    super(409, 'PIN_LIMIT', `At most ${MAX_PINNED_CHATS} chats can be pinned`);
  }
}

/** AnggotaObrolan in the class diagram (docs/backend/architecture.md § Domain model): one member's settings and read marker. */
export class ChatMember {
  private constructor(private state: ChatMemberState) {}

  static fromPersistence(state: ChatMemberState): ChatMember {
    return new ChatMember(state);
  }

  toState(): ChatMemberState {
    return { ...this.state };
  }

  /** `PATCH is_muted`: muted rooms send no push and still count as unread. */
  mute(isMuted: boolean): void {
    this.state.isMuted = isMuted;
  }

  /**
   * `PATCH is_pinned` / `is_archived_for_me` (chats.md § Pin and archive
   * chats): rooms of the member's Messages only (`400 VALIDATION_FAILED` on
   * each field sent), and at most `MAX_PINNED_CHATS` pinned counting this
   * one (`409 PIN_LIMIT`). Pinning keeps an earlier pin's time and
   * unarchives; archiving keeps an earlier archive's time and unpins.
   */
  organize(
    change: ChatOrganization,
    context: OrganizationContext,
    at: Date,
  ): void {
    if (!context.inMessages) {
      const fields = [
        ...(change.isPinned === undefined ? [] : ['is_pinned']),
        ...(change.isArchivedForMe === undefined ? [] : ['is_archived_for_me']),
      ];
      throw new ValidationFailed(
        fields.map((field) => ({
          path: [field],
          code: 'custom',
          message: 'Only chats in your Messages can be pinned or archived',
        })),
      );
    }
    if (change.isPinned === true) {
      if (context.pinnedElsewhere >= MAX_PINNED_CHATS) throw new PinLimit();
      this.state.pinnedAt ??= at;
      this.state.archivedAt = null;
    } else if (change.isPinned === false) this.state.pinnedAt = null;
    if (change.isArchivedForMe === true) {
      this.state.archivedAt ??= at;
      this.state.pinnedAt = null;
    } else if (change.isArchivedForMe === false) this.state.archivedAt = null;
  }

  /** Read up to `at`: the member's own message, or opening the room. */
  markReadAt(at: Date): void {
    this.state.lastReadAt = at;
  }
}
