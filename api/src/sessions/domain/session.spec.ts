import { ValidationFailed } from '../../common/domain-error.js';
import {
  AreaNotNearPin,
  DeadlinePassed,
  ImportantChange,
  NotADraft,
  Session,
  SessionIdConflict,
  SessionNotCancellable,
  SessionNotEditable,
  SessionNotReschedulable,
  UNDER_MINIMUM,
  availableSlots,
  feePerPerson,
  type JoinContext,
  type ReminderKind,
  type SessionPatch,
  type SessionRules,
  type SessionState,
  type SessionStatus,
} from './session.js';

const HOUR = 60 * 60 * 1000;
const NOW = new Date('2026-11-14T12:00:00.000Z');
const at = (hours: number) => new Date(NOW.getTime() + hours * HOUR);
const RULES: SessionRules = {
  now: NOW,
  categories: [
    { id: 1, slug: 'sports' },
    { id: 7, slug: 'others' },
  ],
};
const ID = '5d0b7a6e-62a9-4b0e-9a0f-0c2b8f1e9d11';
const HOST = '6f1c2b6e-1d7e-4a1c-9a43-1f3f6f1b2a10';

/** A valid `open` body: starts in 2 days, default deadline. */
const OPEN: SessionPatch = {
  name: 'Badminton Doubles',
  description: 'Friendly doubles, all levels welcome.',
  categoryId: 1,
  customCategory: null,
  startTime: at(48),
  endTime: at(50),
  confirmationDeadline: null,
  placeId: 'ChIJexample',
  placeName: 'GOR Bintaro',
  address: 'Jl. Bintaro Utama 3A',
  location: { lat: -6.2722, lng: 106.7183 },
  locationNote: 'Court 3',
  areaId: 46,
  feeType: 'split_total',
  feeAmount: 500000,
  minParticipants: 5,
  maxParticipants: 10,
  reservedSlots: 0,
  privacy: 'request',
  autoCancel: false,
};

function issuesOf(run: () => unknown): { path: PropertyKey[] }[] {
  try {
    run();
  } catch (error) {
    if (error instanceof ValidationFailed)
      return error.extra.issues as { path: PropertyKey[] }[];
    throw error;
  }
  throw new Error('expected VALIDATION_FAILED');
}

const paths = (run: () => unknown) => issuesOf(run).map((i) => i.path[0]);

/** A stored session, as the repository loads it, with its deadline 1 h before the start. */
function stored(overrides: Partial<SessionState> = {}): Session {
  const created = Session.create(ID, HOST, 'open', OPEN, RULES).toState();
  return Session.fromPersistence({
    ...created,
    joinedCount: 3,
    confirmationDeadline: at(47),
    ...overrides,
  });
}

function importantFields(session: Session, patch: SessionPatch): string[] {
  try {
    session.update(patch, RULES);
  } catch (error) {
    if (error instanceof ImportantChange)
      return error.extra.important_fields as string[];
    throw error;
  }
  return [];
}

describe('Session', () => {
  describe('open validation', () => {
    it('publishes a valid session with the host counted and the default deadline', () => {
      const state = Session.create(ID, HOST, 'open', OPEN, RULES).toState();
      expect(state).toMatchObject({
        status: 'open',
        joinedCount: 1,
        // A start at least 48 h away: 24 h before it.
        confirmationDeadline: at(24),
      });
      // Less than 48 h away: 1 h before it.
      const soon = { ...OPEN, startTime: at(47), endTime: at(49) };
      expect(
        Session.create(ID, HOST, 'open', soon, RULES).toState()
          .confirmationDeadline,
      ).toEqual(at(46));
    });

    it('lists every missing required field by its request name', () => {
      expect(paths(() => Session.create(ID, HOST, 'open', {}, RULES))).toEqual([
        'name',
        'category_id',
        'start_time',
        'end_time',
        'place_name',
        'address',
        'location',
        'area_id',
        'fee_type',
        'min_participants',
        'max_participants',
        'privacy',
      ]);
    });

    it.each<[string, SessionPatch, string]>([
      ['an unknown category', { categoryId: 99 }, 'category_id'],
      [
        'others without custom_category',
        { categoryId: 7, customCategory: null },
        'custom_category',
      ],
      [
        'custom_category on another category',
        { customCategory: 'Padel' },
        'custom_category',
      ],
      [
        'a start less than 1 h away',
        { startTime: at(0.9), endTime: at(3) },
        'start_time',
      ],
      ['an end not after the start', { endTime: at(48) }, 'end_time'],
      [
        'a deadline later than start − 1 h',
        { confirmationDeadline: at(47.5) },
        'confirmation_deadline',
      ],
      [
        'a deadline in the past',
        { confirmationDeadline: at(-1) },
        'confirmation_deadline',
      ],
      [
        'a free session with a fee',
        { feeType: 'free', feeAmount: 1000 },
        'fee_amount',
      ],
      [
        'a paid fee below 1000',
        { feeType: 'per_person', feeAmount: 999 },
        'fee_amount',
      ],
      [
        'min above max',
        { minParticipants: 6, maxParticipants: 5 },
        'min_participants',
      ],
      [
        'no spot left for the host',
        { maxParticipants: 10, reservedSlots: 10 },
        'reserved_slots',
      ],
    ])('rejects %s on its path', (_case, patch, path) => {
      expect(
        paths(() =>
          Session.create(ID, HOST, 'open', { ...OPEN, ...patch }, RULES),
        ),
      ).toEqual([path]);
    });

    it('accepts others with custom_category, a free session at 0 and reserved_slots up to max − 1', () => {
      expect(() =>
        Session.create(
          ID,
          HOST,
          'open',
          {
            ...OPEN,
            categoryId: 7,
            customCategory: 'Padel',
            feeType: 'free',
            feeAmount: 0,
            reservedSlots: 9,
            confirmationDeadline: at(47),
          },
          RULES,
        ),
      ).not.toThrow();
    });
  });

  describe('checkRetry', () => {
    it('takes a repeat of the body after what changes by itself: the status, the cover and the default deadline', () => {
      for (const [now, lead] of [
        [NOW, 24],
        [at(1), 1],
      ] as const) {
        const created = Session.create(ID, HOST, 'open', OPEN, {
          ...RULES,
          now,
        }).toState();
        expect(created.confirmationDeadline).toEqual(at(48 - lead));
        for (const status of ['open', 'confirmed', 'cancelled'] as const)
          Session.fromPersistence({
            ...created,
            status,
            coverPhotoPath: `${ID}/cover.png`,
          }).checkRetry(HOST, 'open', OPEN);
      }
      // Omitted fields are the defaults a draft was saved with.
      Session.create(ID, HOST, 'draft', { name: 'Someday' }, RULES).checkRetry(
        HOST,
        'draft',
        { name: 'Someday', feeAmount: 0, location: null },
      );
    });

    it('refuses another host, another status and a difference in any field', () => {
      const session = Session.create(ID, HOST, 'open', OPEN, RULES);
      const others: SessionPatch = {
        name: 'Futsal',
        description: null,
        categoryId: 7,
        customCategory: 'Padel',
        startTime: at(49),
        endTime: at(51),
        confirmationDeadline: at(40),
        placeId: null,
        placeName: 'Another venue',
        address: 'Another address',
        location: { lat: -6.2722, lng: 106.7184 },
        locationNote: null,
        areaId: 47,
        feeType: 'per_person',
        feeAmount: 500001,
        minParticipants: 4,
        maxParticipants: 11,
        reservedSlots: 1,
        privacy: 'open',
        autoCancel: true,
      };
      expect(Object.keys(others).sort()).toEqual(Object.keys(OPEN).sort());
      for (const [field, value] of Object.entries(others))
        expect(
          () => session.checkRetry(HOST, 'open', { ...OPEN, [field]: value }),
          field,
        ).toThrow(SessionIdConflict);
      expect(() => session.checkRetry(ID, 'open', OPEN)).toThrow(
        SessionIdConflict,
      );
      expect(() => session.checkRetry(HOST, 'draft', OPEN)).toThrow(
        SessionIdConflict,
      );
      // A deadline the host moved off the default.
      expect(() =>
        stored({ confirmationDeadline: at(40) }).checkRetry(HOST, 'open', OPEN),
      ).toThrow(SessionIdConflict);
    });
  });

  describe('drafts', () => {
    it('saves an empty draft and leaves required fields, clock and fee minimum to publish', () => {
      expect(Session.create(ID, HOST, 'draft', {}, RULES).status).toBe('draft');
      expect(() =>
        Session.create(
          ID,
          HOST,
          'draft',
          {
            categoryId: 7,
            startTime: at(-5),
            confirmationDeadline: at(-7),
            feeType: 'per_person',
            feeAmount: 5,
          },
          RULES,
        ),
      ).not.toThrow();
    });

    it.each<[string, SessionPatch, string]>([
      ['an unknown category', { categoryId: 99 }, 'category_id'],
      [
        'an end not after the start',
        { startTime: at(5), endTime: at(4) },
        'end_time',
      ],
      [
        'a deadline later than start − 1 h',
        { startTime: at(5), confirmationDeadline: at(4.5) },
        'confirmation_deadline',
      ],
      [
        'a free session with a fee',
        { feeType: 'free', feeAmount: 5000 },
        'fee_amount',
      ],
      [
        'min above max',
        { minParticipants: 8, maxParticipants: 4 },
        'min_participants',
      ],
      [
        'reserved_slots = max',
        { maxParticipants: 4, reservedSlots: 4 },
        'reserved_slots',
      ],
    ])(
      'rejects %s, which the table constraints forbid',
      (_case, patch, path) => {
        expect(
          paths(() => Session.create(ID, HOST, 'draft', patch, RULES)),
        ).toEqual([path]);
      },
    );

    it('publishes on the merged draft and fails on what the draft lacks', () => {
      const { name: _name, ...withoutName } = OPEN;
      const draft = Session.create(ID, HOST, 'draft', withoutName, RULES);
      expect(paths(() => draft.update({ status: 'open' }, RULES))).toEqual([
        'name',
      ]);
      draft.update({ name: 'Badminton', status: 'open' }, RULES);
      expect(draft.toState()).toMatchObject({
        status: 'open',
        name: 'Badminton',
      });
    });

    it('drops the times of a draft whose start has passed before applying a change', () => {
      const draft = Session.create(
        ID,
        HOST,
        'draft',
        { startTime: at(2), endTime: at(4) },
        RULES,
      );
      draft.update({ name: 'Later' }, { ...RULES, now: at(3) });
      expect(draft.toState()).toMatchObject({
        startTime: null,
        endTime: null,
        confirmationDeadline: null,
      });
    });

    it('returns the replaced cover', () => {
      const draft = Session.create(ID, HOST, 'draft', {}, RULES);
      const cover = (patch: SessionPatch) =>
        draft.update(patch, RULES).removedCover;
      expect(cover({ coverPhotoPath: `${ID}/a.jpg` })).toBeNull();
      expect(cover({ coverPhotoPath: `${ID}/b.jpg` })).toBe(`${ID}/a.jpg`);
      expect(cover({ coverPhotoPath: null })).toBe(`${ID}/b.jpg`);
    });
  });

  describe('edit classification', () => {
    it.each<[string, SessionPatch]>([
      ['name', { name: 'Doubles Night' }],
      ['description', { description: null }],
      ['cover_photo_path', { coverPhotoPath: `${ID}/c.jpg` }],
      ['location_note', { locationNote: 'Court 4' }],
      ['auto_cancel', { autoCancel: true }],
      ['a max_participants increase', { maxParticipants: 12 }],
      ['a fee_amount decrease', { feeAmount: 400000 }],
      ['a switch to free', { feeType: 'free', feeAmount: 0 }],
      ['a reserved_slots increase up to available_slots', { reservedSlots: 7 }],
      ['unchanged values', { ...OPEN, confirmationDeadline: at(47) }],
    ])('saves %s as regular', (_case, patch) => {
      const session = stored();
      expect(importantFields(session, patch)).toEqual([]);
    });

    it.each<[string, SessionPatch, string[]]>([
      [
        'a max_participants decrease',
        { maxParticipants: 9 },
        ['max_participants'],
      ],
      ['a fee_amount increase', { feeAmount: 600000 }, ['fee_amount']],
      [
        'a fee_type change other than to free',
        { feeType: 'per_person' },
        ['fee_type'],
      ],
      [
        'a min_participants increase',
        { minParticipants: 6 },
        ['min_participants'],
      ],
      [
        'a min_participants decrease on split_total',
        { minParticipants: 4 },
        ['min_participants'],
      ],
      ['a reserved_slots decrease', { reservedSlots: 0 }, ['reserved_slots']],
      [
        'an earlier confirmation_deadline',
        { confirmationDeadline: at(40) },
        ['confirmation_deadline'],
      ],
      [
        'the venue and time fields',
        {
          categoryId: 7,
          customCategory: 'Padel',
          startTime: at(72),
          endTime: at(74),
          placeId: 'ChIJother',
          placeName: 'GOR Cilandak',
          address: 'Jl. Cilandak',
          location: { lat: -6.29, lng: 106.8 },
          areaId: 12,
          privacy: 'open',
        },
        [
          'category_id',
          'start_time',
          'end_time',
          'place_id',
          'place_name',
          'address',
          'location',
          'area_id',
          'privacy',
        ],
      ],
    ])('refuses %s as important and saves nothing', (_case, patch, fields) => {
      const session = stored({ reservedSlots: 2 });
      const before = structuredClone(session.toState());
      expect(importantFields(session, { name: 'Renamed', ...patch })).toEqual(
        fields,
      );
      expect(session.toState()).toEqual(before);
    });

    it('treats a min_participants decrease as regular on per_person and free', () => {
      for (const fee of [
        { feeType: 'per_person', feeAmount: 50000 },
        { feeType: 'free', feeAmount: 0 },
      ] as const)
        expect(importantFields(stored(fee), { minParticipants: 3 })).toEqual(
          [],
        );
    });

    it('rejects reserved_slots beyond available_slots', () => {
      // 10 spots, 3 joined: at most 7 reserved.
      expect(paths(() => stored().update({ reservedSlots: 8 }, RULES))).toEqual(
        ['reserved_slots'],
      );
    });

    it('refuses a deadline change once the deadline passed, but not other regular edits', () => {
      const late = { ...RULES, now: at(30) };
      const session = () => stored({ confirmationDeadline: at(24) });
      expect(() =>
        session().update({ confirmationDeadline: at(40) }, late),
      ).toThrow(DeadlinePassed);
      expect(() => session().update({ name: 'Renamed' }, late)).not.toThrow();
    });

    it('confirms an open session past its deadline when an edit reaches the minimum', () => {
      const late = { ...RULES, now: at(47.5) };
      const session = stored({ joinedCount: 3 });
      session.update({ reservedSlots: 1 }, late);
      expect(session.status).toBe('open');
      session.update({ reservedSlots: 2 }, late);
      expect(session.status).toBe('confirmed');

      const before = stored({ joinedCount: 3 });
      before.update({ reservedSlots: 2 }, RULES);
      expect(before.status).toBe('open');
    });

    it('reports whether an edit changed anything, moved the deadline or confirmed', () => {
      expect(
        stored().update({ ...OPEN, confirmationDeadline: at(47) }, RULES),
      ).toEqual({
        removedCover: null,
        changed: false,
        deadlineMoved: false,
        confirmed: false,
      });
      expect(stored().update({ name: 'Renamed' }, RULES)).toMatchObject({
        changed: true,
        deadlineMoved: false,
      });
      expect(
        stored({ confirmationDeadline: at(24) }).update(
          { confirmationDeadline: at(40) },
          RULES,
        ),
      ).toMatchObject({ changed: true, deadlineMoved: true });
      expect(
        stored().update({ reservedSlots: 2 }, { ...RULES, now: at(47.5) }),
      ).toMatchObject({ changed: true, confirmed: true });
    });

    it('sets the default deadline for the time left when an edit sends null', () => {
      const deadline = (now: Date) => {
        const session = stored({ confirmationDeadline: at(10) });
        session.update({ confirmationDeadline: null }, { ...RULES, now });
        return session.toState().confirmationDeadline;
      };
      expect(deadline(NOW)).toEqual(at(24));
      expect(deadline(at(1))).toEqual(at(47));
      // A default earlier than the stored deadline is an earlier deadline.
      expect(importantFields(stored(), { confirmationDeadline: null })).toEqual(
        ['confirmation_deadline'],
      );
    });

    it.each([
      ['started', { status: 'open' as const }, at(48)],
      [
        'cancelled',
        { status: 'cancelled' as const, cancelReason: 'Rain' },
        NOW,
      ],
      ['finished', { status: 'finished' as const }, NOW],
    ])('refuses edits on a %s session', (_case, overrides, now) => {
      expect(() =>
        stored(overrides).update({ name: 'Renamed' }, { ...RULES, now }),
      ).toThrow(SessionNotEditable);
    });
  });

  describe('preconditions', () => {
    it('cancels open and confirmed sessions before start only', () => {
      const session = stored();
      session.cancel('Court flooded', NOW);
      expect(session.toState()).toMatchObject({
        status: 'cancelled',
        cancelReason: 'Court flooded',
      });
      expect(() => stored().cancel('Late', at(48))).toThrow(
        SessionNotCancellable,
      );
      expect(() => session.cancel('Again', NOW)).toThrow(SessionNotCancellable);
      expect(() =>
        Session.create(ID, HOST, 'draft', {}, RULES).cancel('Draft', NOW),
      ).toThrow(SessionNotCancellable);
    });

    it('deletes drafts only', () => {
      expect(() =>
        Session.create(ID, HOST, 'draft', {}, RULES).checkDeletable(),
      ).not.toThrow();
      expect(() => stored().checkDeletable()).toThrow(NotADraft);
    });

    it('takes cover uploads for drafts and editable sessions', () => {
      expect(() =>
        Session.create(ID, HOST, 'draft', {}, RULES).checkCoverUploadable(NOW),
      ).not.toThrow();
      expect(() => stored().checkCoverUploadable(NOW)).not.toThrow();
      expect(() => stored().checkCoverUploadable(at(49))).toThrow(
        SessionNotEditable,
      );
    });

    it('accepts an area among the nearby ones, or the place’s area while the pin is on the place', () => {
      expect(() => stored().checkAreaNearPin([12, 46], null)).not.toThrow();
      expect(() => stored().checkAreaNearPin([12, 13], null)).toThrow(
        AreaNotNearPin,
      );

      // OPEN's pin with area 46; 0.00008° of latitude is about 9 m.
      const place = {
        placeId: 'ChIJexample',
        location: { lat: -6.27228, lng: 106.7183 },
        areaId: 46,
      };
      expect(() => stored().checkAreaNearPin([12, 13], place)).not.toThrow();
      for (const other of [
        { location: { lat: -6.2723, lng: 106.7183 } }, // about 11 m: moved
        { placeId: 'ChIJother' },
        { areaId: 13 },
      ])
        expect(() =>
          stored().checkAreaNearPin([12, 13], { ...place, ...other }),
        ).toThrow(AreaNotNearPin);
    });
  });

  describe('reschedule', () => {
    const NEW = '7a2d4c1e-3b5f-4e6a-8c9d-0e1f2a3b4c55';
    const times = { startTime: at(72), endTime: at(74) };

    it('copies the old fields, reserved_slots included, applies the body and leaves the old session rescheduled', () => {
      const old = stored({
        reservedSlots: 2,
        confirmationDeadline: at(40),
        coverPhotoPath: `${ID}/0b8e6c2d-1f3a-4b5c-9d7e-2a4f6b8c0d11.png`,
      });
      const before = { ...old.toState() };
      const cover = `${NEW}/1c9f7d3e-2a4b-4c6d-8e0f-3b5a7c9d1e22.png`;
      const replacement = old.reschedule(
        NEW,
        { ...times, locationNote: null },
        cover,
        RULES,
      );
      expect(replacement.toState()).toEqual({
        ...before,
        ...times,
        id: NEW,
        status: 'open',
        joinedCount: 1,
        // Not copied: the default for the new start, and the cover's copy.
        confirmationDeadline: at(48),
        coverPhotoPath: cover,
        locationNote: null,
      });
      expect(old.toState()).toEqual({ ...before, status: 'rescheduled' });
    });

    it('decides the replacement’s own deadline, after one that left the old session under the minimum', () => {
      const old = stored({
        confirmationDeadline: at(-1),
        deadlineOutcome: 'under_minimum',
        leftSinceDeadline: 1,
        minParticipants: 2,
      });
      const replacement = old.reschedule(NEW, times, null, RULES);
      expect(replacement.resolveDeadline(at(48))).toBe('under_minimum');
    });

    it('takes the body’s deadline, and defaults an omitted or null one from the new start', () => {
      const deadline = (fields: SessionPatch) =>
        stored({ confirmationDeadline: at(40) })
          .reschedule(NEW, { ...times, ...fields }, null, RULES)
          .toState().confirmationDeadline;
      expect(deadline({ confirmationDeadline: at(60) })).toEqual(at(60));
      expect(deadline({ confirmationDeadline: null })).toEqual(at(48));
      // A replacement with the same details still gets a fresh deadline.
      expect(
        stored({ confirmationDeadline: at(40) })
          .reschedule(NEW, {}, null, RULES)
          .toState().confirmationDeadline,
      ).toEqual(at(24));
    });

    it.each<[SessionStatus, boolean]>([
      ['open', true],
      ['confirmed', true],
      ['draft', false],
      ['cancelled', false],
      ['rescheduled', false],
      ['finished', false],
    ])('reschedules a %s session before its start: %s', (status, allowed) => {
      const run = () => stored({ status }).reschedule(NEW, times, null, RULES);
      if (allowed) expect(run).not.toThrow();
      else expect(run).toThrow(SessionNotReschedulable);
    });

    it('refuses a session that has started, and a second reschedule', () => {
      const started = stored();
      expect(() =>
        started.reschedule(NEW, times, null, { ...RULES, now: at(48) }),
      ).toThrow(SessionNotReschedulable);
      const old = stored();
      old.reschedule(NEW, times, null, RULES);
      expect(() => old.reschedule(NEW, times, null, RULES)).toThrow(
        SessionNotReschedulable,
      );
    });

    it('runs the full open validation on the replacement and changes nothing when it fails', () => {
      const old = stored();
      const before = { ...old.toState() };
      const fail = (fields: SessionPatch) =>
        paths(() => old.reschedule(NEW, fields, null, RULES));
      // Less than 1 hour away: on start_time only, not on the default deadline.
      expect(fail({ startTime: at(0.5), endTime: at(2) })).toEqual([
        'start_time',
      ]);
      expect(fail({ endTime: at(47) })).toEqual(['end_time']);
      expect(fail({ name: null, feeAmount: 500 })).toEqual([
        'name',
        'fee_amount',
      ]);
      expect(fail({ confirmationDeadline: at(-1) })).toEqual([
        'confirmation_deadline',
      ]);
      expect(old.toState()).toEqual(before);
    });
  });

  // stored(): deadline at(47), start at(48), end at(50), minimum 5, 3 joined.
  describe('job transitions', () => {
    it('confirms at the minimum at the deadline, once', () => {
      const session = stored({ reservedSlots: 2 });
      expect(session.resolveDeadline(at(47))).toBe('confirmed');
      expect(session.status).toBe('confirmed');
      // A rerun, or a session an edit confirmed first: only requests expire.
      expect(session.resolveDeadline(at(47))).toBe('already_confirmed');
      expect(session.status).toBe('confirmed');
      expect(
        stored({ status: 'cancelled' }).resolveDeadline(at(47)),
      ).toBeNull();
    });

    it('cancels below the minimum with auto_cancel, and leaves it open for the host otherwise', () => {
      const auto = stored({ autoCancel: true });
      expect(auto.resolveDeadline(at(47))).toBe('cancelled');
      expect(auto.toState()).toMatchObject({
        status: 'cancelled',
        cancelReason: UNDER_MINIMUM,
      });
      const manual = stored();
      expect(manual.resolveDeadline(at(47))).toBe('under_minimum');
      expect(manual.status).toBe('open');
    });

    it('counts back those who left since the deadline, so the outcome is the one at the deadline', () => {
      // 5 at the deadline, 2 of them left before the job ran.
      const left = { leftSinceDeadline: 2, autoCancel: true };
      expect(stored({ joinedCount: 3, ...left }).resolveDeadline(at(47))).toBe(
        'confirmed',
      );
      expect(stored({ joinedCount: 2, ...left }).resolveDeadline(at(47))).toBe(
        'cancelled',
      );
    });

    it('decides nothing again once the deadline left the session under the minimum', () => {
      const session = stored();
      expect(session.resolveDeadline(at(47))).toBe('under_minimum');
      expect(session.resolveDeadline(at(47))).toBeNull();
      // A host edit since then would have confirmed it; a rerun doesn't.
      const risen = stored({
        reservedSlots: 2,
        deadlineOutcome: 'under_minimum',
      });
      expect(risen.resolveDeadline(at(47))).toBeNull();
      expect(risen.status).toBe('open');
    });

    it('ignores a stale deadline job and sessions no longer open', () => {
      expect(stored({ reservedSlots: 2 }).resolveDeadline(at(46))).toBeNull();
      const cancelled = stored({ status: 'cancelled', cancelReason: 'Rain' });
      expect(cancelled.resolveDeadline(at(47))).toBeNull();
      expect(cancelled.status).toBe('cancelled');
    });

    it('cancels a session still open at its start, and leaves a confirmed one', () => {
      const open = stored();
      expect(open.resolveStart(at(47))).toBeNull();
      expect(open.resolveStart(at(48))).toBe('cancelled');
      expect(open.toState()).toMatchObject({
        status: 'cancelled',
        cancelReason: UNDER_MINIMUM,
      });
      expect(open.resolveStart(at(48))).toBeNull();
      const confirmed = stored({ status: 'confirmed' });
      expect(confirmed.resolveStart(at(48))).toBeNull();
      expect(confirmed.status).toBe('confirmed');
    });

    it('confirms at its start a session whose deadline was never decided, at the minimum as of the deadline', () => {
      const reached = stored({ reservedSlots: 2 });
      expect(reached.resolveStart(at(48))).toBe('confirmed');
      expect(reached.status).toBe('confirmed');
      expect(stored({ leftSinceDeadline: 2 }).resolveStart(at(48))).toBe(
        'confirmed',
      );
      // The deadline left it under the minimum: cancelled whatever the count.
      const decided = stored({
        reservedSlots: 2,
        deadlineOutcome: 'under_minimum',
      });
      expect(decided.resolveStart(at(48))).toBe('cancelled');
      expect(decided.status).toBe('cancelled');
    });

    it('finishes a confirmed session at its end only', () => {
      expect(stored().finish(at(50))).toBe(false);
      const confirmed = stored({ status: 'confirmed' });
      expect(confirmed.finish(at(49))).toBe(false);
      expect(confirmed.finish(at(50))).toBe(true);
      expect(confirmed.status).toBe('finished');
    });

    it('times reminders from the deadline, the start and the end', () => {
      expect(stored().reminderAt('deadline_3h')).toEqual(at(44));
      expect(stored().reminderAt('start_72h')).toEqual(at(-24));
      expect(stored().reminderAt('start_24h')).toEqual(at(24));
      expect(stored().reminderAt('start_1h')).toEqual(at(47));
      expect(stored().reminderAt('attendance')).toEqual(at(50));
    });

    it('keeps a reminder due up to 15 minutes late, while its expected_at matches', () => {
      const due = (kind: ReminderKind, expected: Date, now: Date) =>
        stored().isReminderDue(kind, expected, now);
      expect(due('start_24h', at(24), at(24.25))).toBe(true);
      expect(due('start_24h', at(24), at(24.26))).toBe(false);
      expect(due('start_24h', at(23), at(23))).toBe(false);
      expect(due('deadline_3h', at(44), at(44))).toBe(true);
    });

    it('sends start reminders unless the session is under the minimum after its deadline', () => {
      // start_1h is due with the deadline; the deadline job may not have run.
      expect(stored().isReminderDue('start_1h', at(47), at(47))).toBe(false);
      expect(
        stored({ reservedSlots: 2 }).isReminderDue('start_1h', at(47), at(47)),
      ).toBe(true);
      expect(
        stored({ status: 'confirmed' }).isReminderDue(
          'start_1h',
          at(47),
          at(47),
        ),
      ).toBe(true);
      // It had its minimum at the deadline, and one left since: the job confirms it.
      expect(
        stored({ joinedCount: 4, leftSinceDeadline: 1 }).isReminderDue(
          'start_1h',
          at(47),
          at(47),
        ),
      ).toBe(true);
      // Before the deadline, an open session is still on.
      expect(stored().isReminderDue('start_24h', at(24), at(24))).toBe(true);
      const cancelled = stored({ status: 'cancelled', cancelReason: 'Rain' });
      for (const [kind, instant] of [
        ['deadline_3h', at(44)],
        ['start_24h', at(24)],
        ['attendance', at(50)],
      ] as const)
        expect(cancelled.isReminderDue(kind, instant, instant)).toBe(false);
    });

    it('reminds the host about attendance of a session that took place, whether or not session-end ran first', () => {
      for (const status of ['confirmed', 'finished'] as const)
        expect(
          stored({ status }).isReminderDue('attendance', at(50), at(50)),
        ).toBe(true);
      // Still open at the end: session-start cancelled it, or will.
      expect(stored().isReminderDue('attendance', at(50), at(50))).toBe(false);
    });
  });

  describe('participation rules', () => {
    const friend = {
      invited: false,
      isFriendOfHost: true,
      participation: null,
    };
    const codeOf = (run: () => unknown) => {
      try {
        run();
      } catch (error) {
        return (error as { code: string }).code;
      }
      return null;
    };

    it('checks a join in the documented order and answers by privacy', () => {
      // Fails every check; each step fixes the one reported.
      const state = {
        status: 'cancelled' as const,
        cancelReason: 'Rain',
        privacy: 'friend_only' as const,
        confirmationDeadline: at(-1),
        joinedCount: 10,
      };
      const caller = {
        invited: false,
        isFriendOfHost: false,
        participation: 'rejected',
      };
      const join = (
        overrides: Partial<SessionState>,
        who: JoinContext = caller,
      ) => codeOf(() => stored({ ...state, ...overrides }).checkJoin(who, NOW));

      expect(join({})).toBe('SESSION_NOT_JOINABLE');
      expect(join({ status: 'open', startTime: at(0) })).toBe(
        'SESSION_NOT_JOINABLE',
      );
      expect(join({ status: 'confirmed' })).toBe('DEADLINE_PASSED');
      expect(join({ status: 'confirmed', confirmationDeadline: at(1) })).toBe(
        'NOT_FRIEND_OF_HOST',
      );
      const open = { status: 'open' as const, confirmationDeadline: at(1) };
      expect(join({ ...open, privacy: 'open' })).toBe('REQUEST_REJECTED');
      expect(join(open, { ...caller, isFriendOfHost: true })).toBe(
        'REQUEST_REJECTED',
      );
      expect(join(open, friend)).toBe('SESSION_FULL');
      // Reserved spots count towards the limit.
      expect(join({ ...open, joinedCount: 8, reservedSlots: 2 }, friend)).toBe(
        'SESSION_FULL',
      );

      const free = { ...open, joinedCount: 9 };
      expect(
        stored({ ...free, privacy: 'friend_only' }).checkJoin(friend, NOW),
      ).toBe('joined');
      const stranger = {
        invited: false,
        isFriendOfHost: false,
        participation: 'left',
      };
      expect(
        stored({ ...free, privacy: 'open' }).checkJoin(stranger, NOW),
      ).toBe('joined');
      expect(
        stored({ ...free, privacy: 'request' }).checkJoin(stranger, NOW),
      ).toBe('pending');

      // An invited caller skips checks 5 and 6 and joins a request session
      // directly, but still needs a free spot.
      const invited = { ...caller, invited: true };
      expect(
        stored({ ...free, privacy: 'friend_only' }).checkJoin(invited, NOW),
      ).toBe('joined');
      expect(
        stored({ ...free, privacy: 'request' }).checkJoin(invited, NOW),
      ).toBe('joined');
      expect(join(open, invited)).toBe('SESSION_FULL');
    });

    it('takes invitations and approvals before the deadline and with a free spot only', () => {
      const session = stored({ joinedCount: 10 });
      expect(codeOf(() => session.checkInvite(NOW))).toBe('SESSION_FULL');
      expect(codeOf(() => session.checkApprove(NOW))).toBe('SESSION_FULL');
      expect(session.acceptsParticipants(NOW)).toBe(false);

      const late = stored({ joinedCount: 10, confirmationDeadline: at(-1) });
      expect(codeOf(() => late.checkInvite(NOW))).toBe('DEADLINE_PASSED');
      expect(codeOf(() => late.checkApprove(NOW))).toBe('DEADLINE_PASSED');
      expect(
        codeOf(() => stored({ status: 'finished' }).checkInvite(NOW)),
      ).toBe('SESSION_NOT_JOINABLE');

      const open = stored({ joinedCount: 9 });
      expect(open.acceptsParticipants(NOW)).toBe(true);
      open.admit();
      expect(open.acceptsParticipants(NOW)).toBe(false);
      expect(stored().acceptsParticipants(at(47))).toBe(false);
    });

    it('lets participants leave until the start and reports a rising split_total share', () => {
      // 500000 split with a minimum of 5: above it, each leave raises the share.
      const above = stored({ joinedCount: 6 });
      expect(above.release(NOW)).toBe(true);
      expect(above.feePerPerson?.current).toBe(100000);
      // At the minimum the share is fee / min_participants either way.
      expect(stored({ joinedCount: 5 }).release(NOW)).toBe(false);
      expect(
        stored({
          joinedCount: 6,
          feeType: 'per_person',
          feeAmount: 50000,
        }).release(NOW),
      ).toBe(false);
      // After the deadline (at(47)) until the start (at(48)).
      expect(codeOf(() => stored().release(at(47.9)))).toBeNull();
      expect(codeOf(() => stored().release(at(48)))).toBe(
        'SESSION_NOT_JOINABLE',
      );
      // A cancelled session keeps its participants and its archived chat.
      expect(
        codeOf(() =>
          stored({ status: 'cancelled', cancelReason: 'Rain' }).release(NOW),
        ),
      ).toBe('SESSION_NOT_JOINABLE');
      expect(codeOf(() => stored().checkLeave(HOST))).toBe('HOST_CANNOT_LEAVE');
      expect(codeOf(() => stored().checkLeave(ID))).toBeNull();
    });

    it('opens the attendance window from start until 48 hours after the end', () => {
      const confirmed = stored({ status: 'confirmed' });
      const start = at(48);
      const closes = new Date(at(50).getTime() + 48 * HOUR);
      expect(
        confirmed.attendanceWindowOpen(new Date(start.getTime() - 1)),
      ).toBe(false);
      expect(confirmed.attendanceWindowOpen(start)).toBe(true);
      expect(confirmed.attendanceWindowOpen(closes)).toBe(true);
      expect(
        confirmed.attendanceWindowOpen(new Date(closes.getTime() + 1)),
      ).toBe(false);
      expect(stored({ status: 'finished' }).attendanceWindowOpen(closes)).toBe(
        true,
      );
      // An open session at its start is under the minimum and gets cancelled.
      expect(stored().attendanceWindowOpen(start)).toBe(false);
    });
  });

  describe('derived values', () => {
    const counts = {
      feeAmount: 500000,
      minParticipants: 3,
      maxParticipants: 7,
      joinedCount: 2,
      reservedSlots: 0,
    };

    it('rounds split_total shares up and divides by the minimum until it is reached', () => {
      expect(feePerPerson({ ...counts, feeType: 'split_total' })).toEqual({
        min: 71429,
        max: 166667,
        current: 166667,
      });
      expect(
        feePerPerson({
          ...counts,
          feeType: 'split_total',
          joinedCount: 4,
          reservedSlots: 2,
        }),
      ).toMatchObject({ current: 83334 });
    });

    it('charges per_person and free flat', () => {
      expect(
        feePerPerson({ ...counts, feeType: 'per_person', feeAmount: 25000 }),
      ).toEqual({
        min: 25000,
        max: 25000,
        current: 25000,
      });
      expect(
        feePerPerson({ ...counts, feeType: 'free', feeAmount: 0 }),
      ).toEqual({
        min: 0,
        max: 0,
        current: 0,
      });
      expect(feePerPerson({ ...counts, feeType: null })).toBeNull();
    });

    it('counts free spots without going below 0', () => {
      expect(
        availableSlots({
          maxParticipants: 10,
          joinedCount: 3,
          reservedSlots: 2,
        }),
      ).toBe(5);
      expect(
        availableSlots({
          maxParticipants: 4,
          joinedCount: 4,
          reservedSlots: 1,
        }),
      ).toBe(0);
      expect(
        availableSlots({
          maxParticipants: null,
          joinedCount: 0,
          reservedSlots: 0,
        }),
      ).toBeNull();
    });
  });
});

// Basis path tests (white-box): the IDs match the independent paths in the
// test plan. Paths already run by the tests above are not repeated here.
describe('white-box: feePerPerson (FP)', () => {
  const splitTotal = {
    feeType: 'split_total' as const,
    feeAmount: 500000,
    minParticipants: 5,
    maxParticipants: 10,
    joinedCount: 3,
    reservedSlots: 0,
  };

  it('FP-4 split_total without a minimum has no share yet', () => {
    expect(feePerPerson({ ...splitTotal, minParticipants: null })).toBeNull();
  });

  it('FP-5 split_total with a minimum but no maximum has no share yet', () => {
    expect(feePerPerson({ ...splitTotal, maxParticipants: null })).toBeNull();
  });
});
