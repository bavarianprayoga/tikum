import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { z } from 'zod';
import {
  app,
  as,
  befriend,
  createSession,
  HOUR,
  inviteFriend,
  onboarded,
  participate,
  PIN,
  sessionBody,
  setSession,
  type TestUser,
} from '../harness.js';
import { defOf, fieldsOf, type Def, type Route } from './routes.js';

export type Json = Record<string, unknown>;
/** Real things of one caller, for the ids a route takes. */
export type Scene = Record<
  | 'user_id'
  | 'sessions'
  | 'chats'
  | 'messages'
  | 'invitations'
  | 'friends'
  | 'notifications',
  string
>;
export interface Parts {
  param: Json;
  query?: unknown;
  body?: unknown;
}

export const formatOf = ({ format, checks }: Def) =>
  format ?? checks?.map((c) => c._zod.def.format).find((f) => f);
export const accepts = (schema: z.ZodType, value: unknown) =>
  schema.safeParse(value).success;

/** The longest text `schema` takes, in letters of three bytes. */
export function longest(schema: z.ZodType): string {
  const { checks, innerType, in: before } = defOf(schema);
  const max = checks?.find((c) => c._zod.def.check === 'max_length');
  return max
    ? '€'.repeat(max._zod.def.maximum!)
    : longest((innerType ?? before)!);
}

export function holdsNumber(schema: z.ZodType): boolean {
  const def = defOf(schema);
  return def.type === 'number' || (!!def.out && holdsNumber(def.out));
}

/**
 * A caller, a friend and what `route` names. The two scenes hold a session
 * still to come and one under way, and a group and a direct chat.
 */
export async function world(
  route?: Route,
): Promise<{ caller: TestUser; scenes: Scene[] }> {
  const names =
    route && `${route.path} ${Object.keys(fieldsOf(route)).join(' ')}`;
  const [caller, other] = await Promise.all([onboarded(), onboarded()]);
  const shared = {
    user_id: other.id,
    friends: await befriend(caller, other),
    invitations: '',
    notifications: '',
  };
  const scenes: Scene[] = [
    { ...shared, sessions: '', chats: '', messages: '' },
    { ...shared, sessions: '', chats: '', messages: '' },
  ];
  const needs = (what: RegExp) => !names || what.test(names);
  await Promise.all([
    needs(/session/) &&
      Promise.all(
        scenes.map(async (scene, past) => {
          scene.sessions = (await createSession(caller)).id;
          if (!past) return;
          await participate(scene.sessions, other);
          await setSession(scene.sessions, {
            status: 'confirmed',
            confirmation_deadline: new Date(Date.now() - 2 * HOUR),
            start_time: new Date(Date.now() - HOUR),
            end_time: new Date(Date.now() + HOUR),
          });
        }),
      ),
    needs(/chat|message/) &&
      Promise.all(
        scenes.map(async (scene, direct) => {
          const { body: room } = await as(caller).post(
            '/v1/chats',
            direct
              ? { type: 'direct', user_id: other.id }
              : { type: 'group', name: 'Crew', member_ids: [other.id] },
          );
          scene.chats = room.id;
          const { body: message } = await as(direct ? other : caller).post(
            `/v1/chats/${room.id}/messages`,
            { id: randomUUID(), content: 'Hi' },
          );
          scene.messages = message.id;
        }),
      ),
    needs(/invitations\/|notifications\//) &&
      createSession(other).then(async ({ id }) => {
        const invitations = await inviteFriend(other, id, caller);
        const { body } = await as(caller).get('/v1/notifications');
        for (const scene of scenes)
          Object.assign(scene, {
            invitations,
            notifications: body.items[0].id,
          });
      }),
  ]);
  return { caller, scenes };
}

/** A valid value for the field `name` of `route`, from the scene where it names something. */
export const validIn = (route: Route, scene: Scene) =>
  function valid(name: string, schema: z.ZodType): unknown {
    const segments = route.path.split('/');
    const named: Json = {
      user_id: scene.user_id,
      user_ids: scene.user_id,
      member_ids: scene.user_id,
      mentions: scene.user_id,
      session_id: scene.sessions,
      chat_room_id: scene.chats,
      message_id: scene.messages,
      reply_to_id: scene.messages,
      before: scene.messages,
      after: scene.messages,
      around: scene.messages,
      reason: route.path === '/v1/reports' ? 'something_else' : 'Rain',
      username: `v${randomUUID().slice(0, 8)}`,
      email: 'someone@example.com',
      time_from: '10:00',
      time_to: '20:00',
      lat: PIN.lat,
      lng: PIN.lng,
    };
    const def = defOf(schema);
    switch (def.type) {
      case 'object': {
        const wholes: Record<string, Json> = {
          'post /v1/sessions': sessionBody(),
          'post /v1/reports': { user_id: scene.user_id },
          [`post /v1/chats/:id/messages`]: { content: 'Hi' },
        };
        return {
          ...Object.fromEntries(
            Object.entries(def.shape!)
              .filter(([, field]) => !accepts(field, undefined))
              .map(([key, field]) => [key, valid(key, field)]),
          ),
          ...(name ? {} : wholes[`${route.verb} ${route.path}`]),
        };
      }
      case 'array':
        return [valid(name, def.element!)];
      case 'optional':
      case 'nullable':
      case 'default':
        return valid(name, def.innerType!);
      case 'union':
        return valid(name, def.options![0]);
      case 'pipe':
        return def.out && holdsNumber(def.out)
          ? String((named[name] as number | undefined) ?? 2)
          : valid(name, def.in!);
      case 'enum':
        return Object.values(def.entries!)[0];
      case 'literal':
        return def.values![0];
      case 'boolean':
        return true;
      case 'number':
        return named[name] ?? 2;
    }
    if (name in named) return named[name];
    // `:id` names what the segment before it lists.
    const listed = segments[segments.indexOf(`:${name}`) - 1];
    if (listed === 'users' || listed === 'u') return scene.user_id;
    if (listed === 's') return scene.sessions;
    if (listed in scene) return scene[listed as keyof Scene];
    return formatOf(def) === 'uuid' ? randomUUID() : 'Sample';
  };

export async function send(
  route: Route,
  caller: TestUser,
  parts: Parts,
  headers: Record<string, string> = {},
) {
  const path = route.path.replace(/:(\w+)/g, (_, name: string) =>
    encodeURIComponent(String(parts.param[name])),
  );
  const sent = request(app.getHttpServer())
    [route.verb](path)
    .set({ Authorization: `Bearer ${caller.token}`, ...headers });
  if (parts.query) void sent.query(parts.query as object);
  if (parts.body !== undefined) void sent.send(parts.body as object);
  return sent;
}

/** A valid request to `route`, on the things of `scene`. */
export function validRequest(route: Route, scene: Scene): Parts {
  const valid = validIn(route, scene);
  const parts: Parts = { param: {} };
  for (const { in: at, name, schema } of route.inputs)
    if (at === 'param') parts.param[name!] = valid(name!, schema);
    else parts[at] = valid('', schema);
  return parts;
}
