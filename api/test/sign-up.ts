import { randomUUID } from 'node:crypto';

/**
 * Any bcrypt hash, of the lowest cost. Auth stores a `password_hash` as it is;
 * a user created with a password, or with neither, costs it about 150 ms of
 * CPU to hash one.
 */
const PASSWORD_HASH =
  '$2b$04$g2GJ52.6z/hVi8TJUe7lnuptzuWW7PgF8kpM3q2x.sgq.BASYgzKq';

async function auth<T>(path: string, body: object): Promise<T> {
  const response = await fetch(`${process.env.SUPABASE_URL}/auth/v1/${path}`, {
    method: 'POST',
    headers: {
      apikey: process.env.SUPABASE_SECRET_KEY!,
      'content-type': 'application/json',
    },
    body: JSON.stringify(body),
  });
  return response.json() as Promise<T>;
}

/** Creates a confirmed user through the Auth admin API; returns its id. */
export async function createAuthUser(
  email = `e2e-${randomUUID()}@example.com`,
): Promise<string> {
  const { id } = await auth<{ id: string }>('admin/users', {
    email,
    password_hash: PASSWORD_HASH,
    email_confirm: true,
  });
  return id;
}

/**
 * Creates a confirmed user and signs it in. Through a magic link, which gives
 * the session a password would: checking a password costs Auth another 180 ms
 * of CPU, and the suite signs in about 700 users.
 */
export async function signUp(
  email = `e2e-${randomUUID()}@example.com`,
): Promise<{ id: string; email: string; token: string }> {
  const id = await createAuthUser(email);
  const link = await auth<{ hashed_token: string }>('admin/generate_link', {
    type: 'magiclink',
    email,
  });
  const session = await auth<{ access_token: string }>('verify', {
    type: 'magiclink',
    token_hash: link.hashed_token,
  });
  return { id, email, token: session.access_token };
}
