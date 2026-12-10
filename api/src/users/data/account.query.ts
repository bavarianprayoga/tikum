import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import type { Executor } from '../../database/executor.js';
import type { AccountKind } from '../domain/profile.js';

/**
 * Reads `auth.users`, which Supabase Auth owns and the generated types leave
 * out, for `POST /accounts/lookup` (me.md). Auth compares emails lowercased,
 * as here. An account whose email isn't confirmed counts as none: signing up
 * again sends a new code to the same address.
 */
@Injectable()
export class AccountQuery {
  async kind(db: Executor, email: string): Promise<AccountKind> {
    const { rows } = await sql<{ has_password: boolean }>`
      select coalesce(encrypted_password, '') <> '' as has_password
      from auth.users
      where lower(email) = ${email.toLowerCase()}
        and email_confirmed_at is not null
    `.execute(db);
    if (rows.length === 0) return 'none';
    return rows[0].has_password ? 'password' : 'google';
  }
}
