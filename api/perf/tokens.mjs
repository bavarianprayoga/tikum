// Access tokens for the seeded users, signed with the perf stack's own
// throwaway ES256 key (supabase/signing_keys.json under $TIKUM_PERF_HOME),
// with the header and claims perf Auth itself issues for a password sign-in
// (checked against a real one: README.md § Tokens). The API verifies them
// exactly as in production: JwtAuthGuard against the JWKS it fetches from
// Auth through the proxy, then ProfileGuard's profile lookup. Only `exp` is
// longer than Auth's 1 h, so a run never sees a token expire.
//
//   node tokens.mjs <ttl-hours> < users.tsv > tokens.json
// users.tsv: one `id<TAB>email` per line.
import { importJWK, SignJWT } from 'jose';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

const home = process.env.TIKUM_PERF_HOME ?? join(homedir(), '.cache/tikum-perf');
const ttlHours = Number(process.argv[2] ?? 12);
const issuer = `${process.env.INTERNAL_SUPABASE_URL ?? 'http://tikum-perf-toxiproxy:15433'}/auth/v1`;

const [jwk] = JSON.parse(readFileSync(join(home, 'supabase/signing_keys.json'), 'utf8'));
// The file lists sign and verify in key_ops; WebCrypto refuses verify on a private key.
const { key_ops: _ops, use: _use, ...privateJwk } = jwk;
const key = await importJWK(privateJwk, 'ES256');

const iat = Math.floor(Date.now() / 1000);
const exp = iat + Math.round(ttlHours * 3600);
// A stable session id per user, shaped like Auth's.
const sessionId = (id) => {
  const h = createHash('md5').update(`session/${id}`).digest('hex');
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-4${h.slice(13, 16)}-a${h.slice(17, 20)}-${h.slice(20, 32)}`;
};

const lines = readFileSync(0, 'utf8').trim().split('\n');
const tokens = {};
for (const line of lines) {
  const [id, email] = line.split('\t');
  tokens[id] = await new SignJWT({
    email,
    phone: '',
    app_metadata: { provider: 'email', providers: ['email'] },
    user_metadata: { email_verified: true },
    role: 'authenticated',
    aal: 'aal1',
    amr: [{ method: 'password', timestamp: iat }],
    session_id: sessionId(id),
    is_anonymous: false,
  })
    .setProtectedHeader({ alg: 'ES256', kid: jwk.kid, typ: 'JWT' })
    .setIssuer(issuer)
    .setSubject(id)
    .setAudience('authenticated')
    .setIssuedAt(iat)
    .setExpirationTime(exp)
    .sign(key);
}
process.stdout.write(JSON.stringify({ issuer, iat, exp, tokens }));
