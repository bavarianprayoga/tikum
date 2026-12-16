/**
 * Port to Supabase Auth's admin API (docs/backend/architecture.md § Layers).
 * An abstract class so it doubles as the injection token.
 */
export abstract class AuthAdmin {
  /**
   * Soft-deletes the Auth user: the `auth.users` row stays, so the
   * `profiles` foreign key doesn't cascade, and the user can no longer sign
   * in or refresh (docs/backend/api/me.md § DELETE /me). Done also when
   * the user is already soft-deleted or no longer exists, so a retried
   * `auth-user-delete` job ends (docs/backend/jobs.md § Idempotency).
   */
  abstract softDeleteUser(id: string): Promise<void>;

  /**
   * Bans the Auth user for about 100 years, so they can't sign in or
   * refresh and their email or Google account can't sign up again
   * (docs/backend/api/social.md § Reviewing reports). Repeating it changes
   * nothing.
   */
  abstract banUser(id: string): Promise<void>;
}
