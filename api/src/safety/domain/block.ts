import { ValidationFailed } from '../../common/domain-error.js';

/**
 * Blokir: one user blocking another, unique per direction
 * (docs/backend/database.md § blocks). Both may block each other.
 */
export class Block {
  private constructor(
    readonly blockerId: string,
    readonly blockedId: string,
  ) {}

  /** `POST /blocks` and a report with `block_user` (social.md § POST /blocks): never the blocker themselves. */
  static between(blockerId: string, blockedId: string): Block {
    if (blockerId === blockedId)
      throw new ValidationFailed([
        {
          path: ['user_id'],
          code: 'custom',
          message: "You can't block yourself",
        },
      ]);
    return new Block(blockerId, blockedId);
  }
}
