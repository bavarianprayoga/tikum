/**
 * Port to Supabase Auth's admin API (docs/backend/architecture.md § Layers).
 * An abstract class so it doubles as the injection token.
 */
export abstract class AuthAdmin {
  /**
   * Soft-deletes the Auth user: the `auth.users` row stays, so the
   * `profiles` foreign key doesn't cascade, and the user can no longer sign
   * in or refresh (docs/backend/api/me.md § DELETE /me).
   */
  abstract softDeleteUser(id: string): Promise<void>;
}
