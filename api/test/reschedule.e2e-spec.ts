import { randomUUID } from 'node:crypto';
import { SessionJobsService } from '../src/sessions/session-jobs.service.js';
import {
  app,
  areaId,
  as,
  askToJoin,
  block,
  code,
  createSession,
  db,
  HOUR,
  membersOf,
  nearArea,
  notificationsOf,
  onboarded,
  participate,
  roomOf,
  sessionJobs,
  setSession,
  startApp,
  statusOf,
  stopApp,
  storage,
  type TestUser,
  times,
  uploadCover,
} from './harness.js';

/** About 120 m from `PIN`, with the same nearest areas. */
const NEAR_PIN = { lat: -6.2731, lng: 106.719 };

const formatOf = (locale: string) => ({
  date: new Intl.DateTimeFormat(locale, {
    timeZone: 'Asia/Jakarta',
    weekday: 'short',
    day: 'numeric',
    month: 'short',
  }),
  time: new Intl.DateTimeFormat(locale, {
    timeZone: 'Asia/Jakarta',
    hour: '2-digit',
    minute: '2-digit',
    hourCycle: 'h23',
  }),
});
const EN = formatOf('en-GB');
/** `{when}` of the notification templates: "Sun 15 Nov at 19:00". */
const when = (iso: string) => {
  const instant = new Date(iso);
  return `${EN.date.format(instant)} at ${EN.time.format(instant)}`;
};

describe('Reschedule (e2e)', () => {
  let jobs: SessionJobsService;
  // Ciater in Serpong, not among the 6 areas nearest to `PIN`.
  let farArea: number;
  /** The contract's example body, starting in 3 days on the hour. */
  const create = (host: TestUser, overrides: object = {}) =>
    createSession(host, {
      description: 'Friendly doubles, all levels welcome.',
      location_note: 'Court 3',
      fee_type: 'split_total',
      fee_amount: 500000,
      min_participants: 5,
      reserved_slots: 1,
      privacy: 'request',
      ...overrides,
    });

  const reschedule = (host: TestUser, id: string, body: object) =>
    as(host).post(`/v1/sessions/${id}/reschedule`, body);

  const invitationsOf = (sessionId: string) =>
    db
      .selectFrom('invitations')
      .select(['user_id', 'source', 'status'])
      .where('session_id', '=', sessionId)
      .orderBy('user_id')
      .execute();

  const participationsOf = (sessionId: string) =>
    db
      .selectFrom('participations')
      .select(['user_id', 'status'])
      .where('session_id', '=', sessionId)
      .orderBy('user_id')
      .execute();

  const messagesOf = (roomId: string) =>
    db
      .selectFrom('messages')
      .select(['sender_id', 'kind', 'event', 'subject_id', 'content'])
      .where('chat_room_id', '=', roomId)
      .execute();

  const replacementsOf = (sessionId: string) =>
    db
      .selectFrom('sessions')
      .select('id')
      .where('rescheduled_from_id', '=', sessionId)
      .execute();

  const byId = (list: TestUser[]) =>
    [...list].map((u) => u.id).sort((a, b) => a.localeCompare(b));

  beforeAll(async () => {
    await startApp();
    jobs = app.get(SessionJobsService);
    farArea = await areaId('36.74.01.1001');
  });

  afterAll(stopApp);

  it('reschedules under the minimum with new times, closing the old session and inviting its participants', async () => {
    const host = await onboarded({ name: 'Lina' });
    const joined = await onboarded();
    const alsoJoined = await onboarded();
    const left = await onboarded();
    const blockedByHost = await onboarded();
    const blocker = await onboarded();
    const old = await create(host, { min_participants: 8 });
    for (const user of [joined, alsoJoined, blockedByHost, blocker])
      await participate(old.id, user);
    await participate(old.id, left, 'left');
    await block(host, blockedByHost);
    await block(blocker, host);

    // The deadline passes below the minimum and the host is asked to act.
    const deadline = new Date(Date.now() - 60_000);
    await setSession(old.id, { confirmation_deadline: deadline });
    await jobs.confirmationDeadline({
      session_id: old.id,
      expected_at: deadline.toISOString(),
    });
    const underMinimum = async () => {
      const { body } = await as(host)
        .get('/v1/notifications', { tab: 'sessions' })
        .expect(200);
      return (
        body.items as {
          type: string;
          needs_action: boolean;
          session: { id: string };
        }[]
      ).find((n) => n.type === 'under_minimum' && n.session.id === old.id)!
        .needs_action;
    };
    await expect(underMinimum()).resolves.toBe(true);
    const oldNotifications = await notificationsOf(old.id);

    const next = times(120, 3);
    const { body: replacement } = await reschedule(host, old.id, {
      ...next,
      confirmation_deadline: null,
      auto_cancel: false,
    }).expect(201);
    expect(replacement).toMatchObject({
      ...next,
      confirmation_deadline: new Date(
        new Date(next.start_time).getTime() - 24 * HOUR,
      ).toISOString(),
      status: 'open',
      name: 'Badminton Doubles',
      place_name: 'GOR Bintaro',
      reserved_slots: 1,
      joined_count: 1,
      is_host: true,
      my_participation_status: 'joined',
      rescheduled_from_id: old.id,
      rescheduled_from: { id: old.id, start_time: old.start_time },
      rescheduled_to: null,
      replacement_changes: ['start_time', 'end_time', 'confirmation_deadline'],
    });

    const { body: closed } = await as(host)
      .get(`/v1/sessions/${old.id}`)
      .expect(200);
    expect(closed).toMatchObject({
      status: 'rescheduled',
      cancel_reason: null,
      rescheduled_to: { id: replacement.id, start_time: next.start_time },
      replacement_changes: ['start_time', 'end_time', 'confirmation_deadline'],
      joined_count: 5,
    });

    // The old chat has one rescheduled line and is archived; the new one has
    // the host.
    const oldRoom = await roomOf(old.id);
    await as(host)
      .get(`/v1/chats/${oldRoom.id}`)
      .expect(200)
      .expect(({ body }) => expect(body.is_archived).toBe(true));
    await expect(messagesOf(oldRoom.id)).resolves.toEqual([
      {
        sender_id: host.id,
        kind: 'system',
        event: 'rescheduled',
        subject_id: null,
        content: null,
      },
    ]);
    const newRoom = await roomOf(replacement.id);
    expect(newRoom).toEqual({ id: replacement.chat_room_id });
    await expect(membersOf(newRoom.id)).resolves.toEqual([host.id]);

    // The joined participants other than the host, without either block.
    await expect(invitationsOf(replacement.id)).resolves.toEqual(
      byId([joined, alsoJoined]).map((user_id) => ({
        user_id,
        source: 'reschedule',
        status: 'pending',
      })),
    );
    await expect(notificationsOf(replacement.id)).resolves.toEqual(
      byId([joined, alsoJoined]).map((user_id) => ({
        user_id,
        actor_id: host.id,
        type: 'invitation',
        content: `Lina rescheduled Badminton Doubles to ${when(next.start_time)}.`,
      })),
    );
    for (const hidden of [blocker, blockedByHost])
      await as(hidden).get(`/v1/sessions/${replacement.id}`).expect(404);

    // The new session's jobs; the old session's jobs find it rescheduled.
    expect((await sessionJobs(replacement.id)).map((j) => j.name)).toEqual([
      'session-confirmation-deadline',
      'session-end',
      ...Array<string>(5).fill('session-reminder'),
      'session-start',
    ]);
    const start = new Date(old.start_time as string);
    await jobs.confirmationDeadline({
      session_id: old.id,
      expected_at: deadline.toISOString(),
    });
    await jobs.start({
      session_id: old.id,
      expected_at: old.start_time as string,
    });
    await jobs.reminder(
      {
        session_id: old.id,
        expected_at: new Date(start.getTime() - HOUR).toISOString(),
        kind: 'start_1h',
      },
      new Date(start.getTime() - HOUR),
    );
    await expect(statusOf(old.id)).resolves.toEqual({
      status: 'rescheduled',
      cancel_reason: null,
    });
    await expect(notificationsOf(old.id)).resolves.toEqual(oldNotifications);
    await expect(underMinimum()).resolves.toBe(false);

    // The invitee acts on the notification and joins the new session.
    const { body: feed } = await as(joined)
      .get('/v1/notifications', { tab: 'sessions' })
      .expect(200);
    const invitation = (
      feed.items as {
        type: string;
        needs_action: boolean;
        refs: { invitation_id: string };
        session: { id: string };
      }[]
    ).find((n) => n.type === 'invitation')!;
    expect(invitation).toMatchObject({
      needs_action: true,
      session: { id: replacement.id },
    });
    const { body: invited } = await as(joined)
      .get(`/v1/sessions/${replacement.id}`)
      .expect(200);
    expect(invited.my_invitation).toMatchObject({
      id: invitation.refs.invitation_id,
      source: 'reschedule',
      status: 'pending',
      invited_by: null,
    });
    const { body: accepted } = await as(joined)
      .patch(`/v1/invitations/${invitation.refs.invitation_id}`, {
        status: 'accepted',
      })
      .expect(200);
    expect(accepted).toMatchObject({
      my_participation_status: 'joined',
      joined_count: 2,
      my_invitation: null,
    });
    await expect(membersOf(newRoom.id)).resolves.toEqual(byId([host, joined]));
  });

  it('replaces the session for an important edit, expiring pending requests and inviting the joined participants and pending invitees', async () => {
    const host = await onboarded({ name: 'Lina' });
    const joined = await onboarded();
    const requester = await onboarded();
    const invitee = await onboarded();
    const blockedInvitee = await onboarded();
    const left = await onboarded();
    const old = await create(host);
    await participate(old.id, joined);
    await askToJoin(old.id, requester);
    await participate(old.id, left, 'left');
    await db
      .insertInto('invitations')
      .values(
        [invitee, blockedInvitee].map((user) => ({
          session_id: old.id,
          user_id: user.id,
          source: 'friend',
          status: 'pending',
        })),
      )
      .execute();
    await block(blockedInvitee, host);

    // The venue fields of the rejected PATCH, with the same start.
    const venue = {
      place_name: 'GOR Cilandak',
      address: 'Jl. Cilandak KKO',
      location: NEAR_PIN,
      area_id: nearArea,
    };
    await as(host)
      .patch(`/v1/sessions/${old.id}`, venue)
      .expect(409)
      .expect(code('IMPORTANT_CHANGE'));
    const { body: replacement } = await reschedule(host, old.id, venue).expect(
      201,
    );
    const { area_id, ...shown } = venue;
    expect(replacement).toMatchObject({
      ...shown,
      area: { id: area_id },
      start_time: old.start_time,
      confirmation_deadline: old.confirmation_deadline,
      status: 'open',
      rescheduled_from: { id: old.id, start_time: old.start_time },
      replacement_changes: ['place_name', 'address', 'location'],
    });

    await expect(participationsOf(old.id)).resolves.toEqual(
      expect.arrayContaining([
        { user_id: joined.id, status: 'joined' },
        { user_id: left.id, status: 'left' },
      ]),
    );
    await expect(
      db
        .selectFrom('join_requests')
        .select(['user_id', 'status'])
        .where('session_id', '=', old.id)
        .execute(),
    ).resolves.toEqual([{ user_id: requester.id, status: 'expired' }]);
    const byUser = (a: { user_id: string }, b: { user_id: string }) =>
      a.user_id.localeCompare(b.user_id);
    await expect(invitationsOf(old.id)).resolves.toEqual(
      [invitee, blockedInvitee]
        .map((user) => ({
          user_id: user.id,
          source: 'friend',
          status: 'expired',
        }))
        .sort(byUser),
    );
    await expect(invitationsOf(replacement.id)).resolves.toEqual(
      [
        { user_id: joined.id, source: 'reschedule', status: 'pending' },
        { user_id: invitee.id, source: 'reschedule', status: 'pending' },
      ].sort(byUser),
    );
    // The joined participant and the invitee hear of it, not the invitee
    // blocked either way with the host: no request_expired.
    await expect(notificationsOf(old.id)).resolves.toEqual([]);
    await expect(notificationsOf(replacement.id)).resolves.toEqual(
      [joined, invitee]
        .map((user) => ({
          user_id: user.id,
          actor_id: host.id,
          type: 'invitation',
          content: 'Lina replaced Badminton Doubles with a new session.',
        }))
        .sort(byUser),
    );
    await expect(participationsOf(replacement.id)).resolves.toEqual([
      { user_id: host.id, status: 'joined' },
    ]);
  });

  it('copies the cover into the new session’s folder, and a session without one gets none', async () => {
    const host = await onboarded();
    const old = await create(host);
    const path = await uploadCover(host, old.id);
    await as(host)
      .patch(`/v1/sessions/${old.id}`, { cover_photo_path: path })
      .expect(200);

    // An empty body: the same details, which still pass validation.
    const { body: replacement } = await reschedule(host, old.id, {}).expect(
      201,
    );
    // Its own object under the same name.
    expect(replacement.cover_photo_path).toBe(
      `${replacement.id}/${path.split('/')[1]}`,
    );
    expect(replacement.replacement_changes).toEqual([]);
    const { body: closed } = await as(host)
      .get(`/v1/sessions/${old.id}`)
      .expect(200);
    expect(closed).toMatchObject({
      cover_photo_path: path,
      replacement_changes: [],
    });
    for (const url of [closed.cover_photo_url, replacement.cover_photo_url])
      expect((await fetch(url as string)).status).toBe(200);

    const bare = await create(host);
    const { body: bareReplacement } = await reschedule(host, bare.id, {
      name: 'Doubles Night',
    }).expect(201);
    expect(bareReplacement).toMatchObject({
      cover_photo_path: null,
      cover_photo_url: null,
      replacement_changes: ['name'],
    });
    expect(
      (await storage.from('session-covers').list(bareReplacement.id)).data,
    ).toEqual([]);
  });

  it('answers 404, 403 NOT_HOST and 409 SESSION_NOT_RESCHEDULABLE before validating the body', async () => {
    const host = await onboarded();
    const other = await onboarded();
    const blocked = await onboarded();
    const session = await create(host);
    const next = times(120, 3);

    await reschedule(host, randomUUID(), next).expect(404);
    await reschedule(other, session.id, next)
      .expect(403)
      .expect(code('NOT_HOST'));
    await block(host, blocked);
    await reschedule(blocked, session.id, next).expect(404);
    const { body: draft } = await as(host)
      .post('/v1/sessions', { status: 'draft', name: 'Draft' })
      .expect(201);
    await reschedule(other, draft.id, next).expect(404);

    const conflict = async (id: string) =>
      reschedule(host, id, { ...next, start_time: null })
        .expect(409)
        .expect(code('SESSION_NOT_RESCHEDULABLE'));
    await conflict(draft.id);
    const cancelled = await create(host);
    await as(host)
      .post(`/v1/sessions/${cancelled.id}/cancel`, { reason: 'Rain' })
      .expect(200);
    await conflict(cancelled.id);
    const started = await create(host);
    const startedAt = new Date(Date.now() - 60_000);
    await setSession(started.id, {
      start_time: startedAt,
      end_time: new Date(startedAt.getTime() + 2 * HOUR),
      confirmation_deadline: new Date(startedAt.getTime() - HOUR),
      status: 'confirmed',
    });
    await conflict(started.id);
    await reschedule(host, session.id, next).expect(201);
    await conflict(session.id);
    await expect(replacementsOf(session.id)).resolves.toHaveLength(1);
  });

  it('answers 400 for status or an unknown key, an invalid merged session and an area away from the pin, changing nothing', async () => {
    const host = await onboarded();
    const session = await create(host);

    for (const body of [{ status: 'open' }, { cover_photo_path: null }])
      await reschedule(host, session.id, body)
        .expect(400)
        .expect(code('VALIDATION_FAILED'));

    const soon = new Date(Date.now() + 30 * 60_000);
    await reschedule(host, session.id, {
      start_time: soon.toISOString(),
      end_time: new Date(soon.getTime() + HOUR).toISOString(),
    })
      .expect(400)
      .expect(({ body }) =>
        expect(body.issues.map((i: { path: string[] }) => i.path)).toEqual([
          ['start_time'],
        ]),
      );
    await reschedule(host, session.id, { min_participants: 11 })
      .expect(400)
      .expect(({ body }) =>
        expect(body.issues.map((i: { path: string[] }) => i.path)).toEqual([
          ['min_participants'],
        ]),
      );

    // A pin and area sent with the body get the area rule of POST /sessions.
    await reschedule(host, session.id, { area_id: farArea })
      .expect(400)
      .expect(code('AREA_NOT_NEAR_PIN'));

    await expect(statusOf(session.id)).resolves.toEqual({
      status: 'open',
      cancel_reason: null,
    });
    await expect(replacementsOf(session.id)).resolves.toEqual([]);
  });

  it('lets exactly one of two concurrent reschedules through', async () => {
    const host = await onboarded();
    const session = await create(host);
    const next = times(120, 3);
    const statuses = (
      await Promise.all([
        reschedule(host, session.id, next),
        reschedule(host, session.id, next),
      ])
    )
      .map((r) => r.status)
      .sort((a, b) => a - b);
    expect(statuses).toEqual([201, 409]);
    await expect(replacementsOf(session.id)).resolves.toHaveLength(1);
  });
});
