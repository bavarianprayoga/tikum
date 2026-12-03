export interface ChatMemberState {
  chatRoomId: string;
  userId: string;
  isMuted: boolean;
  lastReadAt: Date | null;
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

  /** Read up to `at`: the member's own message, or opening the room. */
  markReadAt(at: Date): void {
    this.state.lastReadAt = at;
  }
}
