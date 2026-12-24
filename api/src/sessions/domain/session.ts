import {
  DomainError,
  ValidationFailed,
  type ValidationIssue,
} from '../../common/domain-error.js';
import type { NoticeSession } from '../../notifications/domain/notification-factory.js';
import type { LatLng } from '../../reference/domain/places-provider.js';

export type SessionStatus =
  'draft' | 'open' | 'confirmed' | 'cancelled' | 'rescheduled' | 'finished';
export type FeeType = 'free' | 'per_person' | 'split_total';
export type Privacy = 'open' | 'request' | 'friend_only';

/** The fields a host sets through `POST` and `PATCH /sessions` (docs/backend/api/sessions.md). */
export interface SessionFields {
  name: string | null;
  description: string | null;
  categoryId: number | null;
  customCategory: string | null;
  coverPhotoPath: string | null;
  startTime: Date | null;
  endTime: Date | null;
  confirmationDeadline: Date | null;
  placeId: string | null;
  placeName: string | null;
  address: string | null;
  location: LatLng | null;
  locationNote: string | null;
  areaId: number | null;
  feeType: FeeType | null;
  feeAmount: number;
  minParticipants: number | null;
  maxParticipants: number | null;
  reservedSlots: number;
  privacy: Privacy | null;
  autoCancel: boolean;
}

export interface SessionState extends SessionFields {
  id: string;
  hostId: string;
  status: SessionStatus;
  cancelReason: string | null;
  /** Participations with status `joined`, host included. */
  joinedCount: number;
  /**
   * Participants who left from the confirmation deadline on (participation.md
   * § POST /sessions/{id}/leave). The deadline is decided with them, on the
   * participants it had then, not when the job runs.
   */
  leftSinceDeadline: number;
  /**
   * Whether the session had its minimum at the confirmation deadline, once
   * the deadline is decided (jobs.md § session-confirmation-deadline); `null`
   * before, and when an edit confirmed the session first.
   */
  deadlineOutcome: DeadlineOutcome | null;
}

export type DeadlineOutcome = 'met' | 'under_minimum';

/** A partial update: omitted fields stay, `null` clears a nullable one. */
export type SessionPatch = Partial<SessionFields>;

/** What the rules need besides the session: the clock and the categories (for `others`). */
export interface SessionRules {
  now: Date;
  categories: readonly { id: number; slug: string }[];
}

/**
 * Request field names, in the order of the `POST /sessions` body. Issue paths
 * and `important_fields` use them.
 */
const FIELD_NAMES = {
  name: 'name',
  description: 'description',
  categoryId: 'category_id',
  customCategory: 'custom_category',
  coverPhotoPath: 'cover_photo_path',
  startTime: 'start_time',
  endTime: 'end_time',
  confirmationDeadline: 'confirmation_deadline',
  placeId: 'place_id',
  placeName: 'place_name',
  address: 'address',
  location: 'location',
  locationNote: 'location_note',
  areaId: 'area_id',
  feeType: 'fee_type',
  feeAmount: 'fee_amount',
  minParticipants: 'min_participants',
  maxParticipants: 'max_participants',
  reservedSlots: 'reserved_slots',
  privacy: 'privacy',
  autoCancel: 'auto_cancel',
} as const satisfies Record<keyof SessionFields, string>;

/** The fields of a session created with an empty body: the columns' defaults. */
const EMPTY: SessionFields = {
  name: null,
  description: null,
  categoryId: null,
  customCategory: null,
  coverPhotoPath: null,
  startTime: null,
  endTime: null,
  confirmationDeadline: null,
  placeId: null,
  placeName: null,
  address: null,
  location: null,
  locationNote: null,
  areaId: null,
  feeType: null,
  feeAmount: 0,
  minParticipants: null,
  maxParticipants: null,
  reservedSlots: 0,
  privacy: null,
  autoCancel: false,
};

type Field = keyof SessionFields;
const FIELDS = Object.keys(FIELD_NAMES) as Field[];

/** Required for every status except `draft` (the `sessions_complete_check` constraint). */
const REQUIRED: readonly Field[] = [
  'name',
  'categoryId',
  'startTime',
  'endTime',
  'placeName',
  'address',
  'location',
  'areaId',
  'feeType',
  'minParticipants',
  'maxParticipants',
  'privacy',
];

const HOUR_MS = 60 * 60 * 1000;

/**
 * Attendance can be recorded until this long after `end_time`
 * (participation.md § PUT /sessions/{id}/attendance).
 */
const ATTENDANCE_WINDOW_MS = 48 * HOUR_MS;

/**
 * The deadline when none is given (sessions.md § Validation for `status:
 * "open"`): 24 h before a start at least 48 h after `now`, which leaves a day
 * to join, else 1 h before the start.
 */
function defaultDeadline(start: Date, now: Date): Date {
  const lead =
    start.getTime() - now.getTime() >= 48 * HOUR_MS ? 24 * HOUR_MS : HOUR_MS;
  return new Date(start.getTime() - lead);
}

/** Whether `deadline` is a default for `start`; which of the two depends on when the session was published. */
function isDefaultDeadline(deadline: Date, start: Date): boolean {
  const lead = start.getTime() - deadline.getTime();
  return lead === 24 * HOUR_MS || lead === HOUR_MS;
}

/** `cancel_reason` of a system cancellation (database.md § sessions). */
export const UNDER_MINIMUM = 'under_minimum';

/** `cancel_reason` of a session cancelled because its host deleted their account (me.md § DELETE /me). */
export const ACCOUNT_DELETED = 'account_deleted';

/** `cancel_reason` of a session removed by a report decision (social.md § Reviewing reports). */
export const REMOVED = 'removed';

/** The `cancel_reason` values a host can't write as their own. */
export const RESERVED_CANCEL_REASONS = [
  UNDER_MINIMUM,
  ACCOUNT_DELETED,
  REMOVED,
];

/** `session-reminder` kinds (jobs.md § session-reminder). */
export const REMINDER_KINDS = [
  'deadline_3h',
  'start_72h',
  'start_24h',
  'start_1h',
  'attendance',
] as const;
export type ReminderKind = (typeof REMINDER_KINDS)[number];

/** A reminder that runs later than this after its instant (the API was down) is dropped. */
const REMINDER_LATENESS_MS = 15 * 60 * 1000;

/**
 * What `session-confirmation-deadline` did (jobs.md § session-confirmation-deadline).
 * `already_confirmed`: an edit after the deadline confirmed the session
 * before the job ran, so only the pending requests expire.
 */
export type DeadlineTransition =
  'confirmed' | 'cancelled' | 'under_minimum' | 'already_confirmed';

/** What a `PATCH` did, for the caller's side effects. */
export interface SessionUpdate {
  /** The cover it replaced or removed, which the caller deletes from Storage after the commit. */
  removedCover: string | null;
  /**
   * A published session's edit changed a field. Fields sent with their
   * current value don't count. Always `false` for a draft.
   */
  changed: boolean;
  /** The edit moved the confirmation deadline. */
  deadlineMoved: boolean;
  /** The edit brought the session to its minimum after the deadline and confirmed it. */
  confirmed: boolean;
}

/** The smallest non-free fee (sessions.md § Validation). */
const MIN_FEE = 1000;

export class SessionNotFound extends DomainError {
  constructor() {
    super(404, 'NOT_FOUND', 'Session not found');
  }
}

export class SessionIdConflict extends DomainError {
  constructor() {
    super(
      409,
      'SESSION_ID_CONFLICT',
      'This session id was already used for a different session',
    );
  }
}

export class NotHost extends DomainError {
  constructor() {
    super(403, 'NOT_HOST', "Only the session's host may do this");
  }
}

export class SessionNotEditable extends DomainError {
  constructor() {
    super(
      409,
      'SESSION_NOT_EDITABLE',
      'The session has started or is no longer open or confirmed',
    );
  }
}

export class ImportantChange extends DomainError {
  constructor(fields: string[]) {
    super(409, 'IMPORTANT_CHANGE', 'These changes create a new session.', {
      important_fields: fields,
    });
  }
}

export class DeadlinePassed extends DomainError {
  constructor() {
    super(409, 'DEADLINE_PASSED', 'The confirmation deadline has passed');
  }
}

export class NotADraft extends DomainError {
  constructor() {
    super(409, 'NOT_A_DRAFT', 'Only drafts can be deleted; cancel instead');
  }
}

export class SessionNotCancellable extends DomainError {
  constructor() {
    super(
      409,
      'SESSION_NOT_CANCELLABLE',
      'The session has started or is no longer open or confirmed',
    );
  }
}

export class SessionNotReschedulable extends DomainError {
  constructor() {
    super(
      409,
      'SESSION_NOT_RESCHEDULABLE',
      'The session has started, is no longer open or confirmed, or was already rescheduled',
    );
  }
}

export class SessionNotJoinable extends DomainError {
  constructor() {
    super(
      409,
      'SESSION_NOT_JOINABLE',
      'The session is a draft, cancelled, rescheduled, finished or already started',
    );
  }
}

export class NotFriendOfHost extends DomainError {
  constructor() {
    super(403, 'NOT_FRIEND_OF_HOST', "Only the host's friends may join");
  }
}

export class RequestRejected extends DomainError {
  constructor() {
    super(409, 'REQUEST_REJECTED', 'The host rejected your request');
  }
}

export class SessionFull extends DomainError {
  constructor() {
    super(409, 'SESSION_FULL', 'This session has no free spots.');
  }
}

export class HostCannotLeave extends DomainError {
  constructor() {
    super(
      409,
      'HOST_CANNOT_LEAVE',
      'Hosts cancel their session instead of leaving it',
    );
  }
}

export class AttendanceWindowClosed extends DomainError {
  constructor() {
    super(
      409,
      'ATTENDANCE_WINDOW_CLOSED',
      'Attendance can be recorded from start time until 48 hours after end time',
    );
  }
}

/** What the join checks need to know about the caller (participation.md § POST /sessions/{id}/join). */
export interface JoinContext {
  /** The caller has a pending invitation, which joining accepts. */
  invited: boolean;
  isFriendOfHost: boolean;
  /** The caller's participation status, `null` without a row. */
  participation: string | null;
}

export class LocationRequired extends DomainError {
  constructor() {
    super(
      400,
      'LOCATION_REQUIRED',
      'A distance filter or sort needs lat/lng or a home district',
    );
  }
}

export class AreaNotNearPin extends DomainError {
  constructor() {
    super(
      400,
      'AREA_NOT_NEAR_PIN',
      'area_id is neither one of the 6 areas nearest to the location nor the area of the place at the location',
    );
  }
}

/** Where Google puts a place, and the area matched for its address (reference-data.md § Area matching). */
export interface PlaceArea {
  placeId: string;
  location: LatLng;
  areaId: number;
}

/**
 * A pin this close to where Google puts the place still marks the place, so
 * the place's area is accepted; a pin dragged further gets the 6 nearest
 * areas only (sessions.md § Validation).
 */
const PLACE_PIN_TOLERANCE_M = 10;

/** Great-circle distance in metres (haversine, mean Earth radius). */
function metresBetween(a: LatLng, b: LatLng): number {
  const rad = Math.PI / 180;
  const h =
    Math.sin(((b.lat - a.lat) * rad) / 2) ** 2 +
    Math.cos(a.lat * rad) *
      Math.cos(b.lat * rad) *
      Math.sin(((b.lng - a.lng) * rad) / 2) ** 2;
  return 2 * 6_371_008.8 * Math.asin(Math.sqrt(h));
}

/** `max(0, max_participants − joined_count − reserved_slots)`; `null` while a draft has no maximum. */
export function availableSlots(s: {
  maxParticipants: number | null;
  joinedCount: number;
  reservedSlots: number;
}): number | null {
  if (s.maxParticipants === null) return null;
  return Math.max(0, s.maxParticipants - s.joinedCount - s.reservedSlots);
}

/**
 * The per-person share (objects.md § Session): `split_total` shares are
 * rounded up, so they never add up to less than the total. `null` while a
 * draft lacks one of the inputs.
 */
export function feePerPerson(s: {
  feeType: FeeType | null;
  feeAmount: number;
  minParticipants: number | null;
  maxParticipants: number | null;
  joinedCount: number;
  reservedSlots: number;
}): { min: number; max: number; current: number } | null {
  switch (s.feeType) {
    case null:
      return null;
    case 'free':
      return { min: 0, max: 0, current: 0 };
    case 'per_person':
      return { min: s.feeAmount, max: s.feeAmount, current: s.feeAmount };
    case 'split_total': {
      if (s.minParticipants === null || s.maxParticipants === null) return null;
      const filled = Math.max(
        s.joinedCount + s.reservedSlots,
        s.minParticipants,
      );
      return {
        min: Math.ceil(s.feeAmount / s.maxParticipants),
        max: Math.ceil(s.feeAmount / s.minParticipants),
        current: Math.ceil(s.feeAmount / filled),
      };
    }
  }
}

/** Equal values; times by instant, the pin by its coordinates. */
function same(a: SessionFields[Field], b: SessionFields[Field]): boolean {
  if (a instanceof Date || b instanceof Date)
    return (
      a instanceof Date && b instanceof Date && a.getTime() === b.getTime()
    );
  if (typeof a === 'object' && typeof b === 'object' && a && b)
    return a.lat === b.lat && a.lng === b.lng;
  return a === b;
}

/** Sesi in the class diagram (docs/backend/architecture.md § Domain model). */
export class Session {
  private constructor(private state: SessionState) {}

  static fromPersistence(state: SessionState): Session {
    return new Session(state);
  }

  /**
   * `POST /sessions`: a draft checked by the draft rules, or a session
   * published straight away (sessions.md § POST /sessions).
   */
  static create(
    id: string,
    hostId: string,
    status: 'draft' | 'open',
    fields: SessionPatch,
    rules: SessionRules,
  ): Session {
    const session = new Session({
      id,
      hostId,
      status: 'draft',
      cancelReason: null,
      joinedCount: 0,
      leftSinceDeadline: 0,
      deadlineOutcome: null,
      ...EMPTY,
    });
    session.change(fields, status === 'open', rules);
    return session;
  }

  /**
   * A `POST /sessions` with an `id` that's already stored as this session
   * (conventions.md § Idempotency and retries): a retry when it's the same
   * host's and its fields are the stored ones, else `409
   * SESSION_ID_CONFLICT`. What changes without an edit of those fields
   * doesn't count: a published session's status, a cover the body doesn't
   * send, and which default deadline a `null` got.
   */
  checkRetry(
    hostId: string,
    status: 'draft' | 'open',
    fields: SessionPatch,
  ): void {
    const stored = this.state;
    const sent = merge({ ...EMPTY }, fields);
    const matches = (f: Field) =>
      (f === 'coverPhotoPath' && fields.coverPhotoPath === undefined) ||
      same(sent[f], stored[f]) ||
      (f === 'confirmationDeadline' &&
        sent.confirmationDeadline === null &&
        status === 'open' &&
        isDefaultDeadline(stored.confirmationDeadline!, stored.startTime!));
    if (
      stored.hostId !== hostId ||
      (stored.status === 'draft') !== (status === 'draft') ||
      !FIELDS.every(matches)
    )
      throw new SessionIdConflict();
  }

  get id(): string {
    return this.state.id;
  }

  get hostId(): string {
    return this.state.hostId;
  }

  get status(): SessionStatus {
    return this.state.status;
  }

  get location(): LatLng | null {
    return this.state.location;
  }

  get areaId(): number | null {
    return this.state.areaId;
  }

  get placeId(): string | null {
    return this.state.placeId;
  }

  get coverPhotoPath(): string | null {
    return this.state.coverPhotoPath;
  }

  /** The per-person share (objects.md § Session, computed fields). */
  get feePerPerson(): { min: number; max: number; current: number } | null {
    return feePerPerson(this.state);
  }

  /**
   * `POST /sessions/{id}/join`, checks 3–7 in order (participation.md):
   * joinable, before the deadline, a friend on `friend_only`, not rejected,
   * a free spot. An invited caller skips checks 5 and 6 and joins directly,
   * as `PATCH /invitations/{id}` does (participation.md). Returns the
   * status the caller gets.
   */
  checkJoin(caller: JoinContext, now: Date): 'joined' | 'pending' {
    if (!this.isBeforeStart(now)) throw new SessionNotJoinable();
    if (now >= this.state.confirmationDeadline!) throw new DeadlinePassed();
    if (!caller.invited) {
      if (this.state.privacy === 'friend_only' && !caller.isFriendOfHost)
        throw new NotFriendOfHost();
      if (caller.participation === 'rejected') throw new RequestRejected();
    }
    if (availableSlots(this.state) === 0) throw new SessionFull();
    return caller.invited || this.state.privacy !== 'request'
      ? 'joined'
      : 'pending';
  }

  /** `POST /sessions/{id}/invitations`: joinable, before the deadline, a free spot, in that order. */
  checkInvite(now: Date): void {
    if (!this.isBeforeStart(now)) throw new SessionNotJoinable();
    if (now >= this.state.confirmationDeadline!) throw new DeadlinePassed();
    if (availableSlots(this.state) === 0) throw new SessionFull();
  }

  /**
   * Approving a join request under the session lock (participation.md §
   * PATCH /sessions/{id}/participants/{user_id}): before the deadline, then
   * a free spot.
   */
  checkApprove(now: Date): void {
    if (now >= this.state.confirmationDeadline!) throw new DeadlinePassed();
    if (availableSlots(this.state) === 0) throw new SessionFull();
  }

  /**
   * Whether the session takes a new participant now: joinable, before the
   * deadline, with a free spot. An invitation is valid exactly while this
   * holds (participation.md § PATCH /invitations/{id}).
   */
  acceptsParticipants(now: Date): boolean {
    return (
      this.isBeforeStart(now) &&
      now < this.state.confirmationDeadline! &&
      availableSlots(this.state)! > 0
    );
  }

  /** A participation became `joined`, after one of the checks above. */
  admit(): void {
    this.state.joinedCount += 1;
  }

  /** `POST /sessions/{id}/leave`: hosts cancel instead (participation.md). */
  checkLeave(userId: string): void {
    if (userId === this.state.hostId) throw new HostCannotLeave();
  }

  /**
   * A joined participant leaves: allowed on an `open` or `confirmed`
   * session before its start (a cancelled or rescheduled one keeps its
   * participants and its archived chat), after the deadline too
   * (participation.md § POST /sessions/{id}/leave). Returns whether
   * `fee_per_person.current` rose, which only happens on `split_total`.
   */
  release(now: Date): boolean {
    if (!this.isBeforeStart(now)) throw new SessionNotJoinable();
    if (this.isPastDeadline(now)) this.state.leftSinceDeadline += 1;
    return this.releaseSpot();
  }

  /**
   * A joined participant's spot freed without the leave rules: their
   * account was deleted (me.md § DELETE /me), and the caller picked the
   * upcoming sessions. Returns whether `fee_per_person.current` rose.
   */
  releaseSpot(): boolean {
    const before = this.feePerPerson!.current;
    this.state.joinedCount -= 1;
    return this.feePerPerson!.current > before;
  }

  /**
   * `PUT /sessions/{id}/attendance` (participation.md): `confirmed` or
   * `finished`, from `start_time` until 48 hours after `end_time`, both
   * instants included.
   */
  attendanceWindowOpen(now: Date): boolean {
    const { status, startTime, endTime } = this.state;
    return (
      (status === 'confirmed' || status === 'finished') &&
      now >= startTime! &&
      now.getTime() <= endTime!.getTime() + ATTENDANCE_WINDOW_MS
    );
  }

  /** A published session's details for its notifications. */
  toNotice(): NoticeSession {
    const s = this.state;
    return {
      id: s.id,
      hostId: s.hostId,
      name: s.name!,
      startTime: s.startTime!,
      confirmationDeadline: s.confirmationDeadline!,
      placeName: s.placeName!,
      minParticipants: s.minParticipants!,
      filled: s.joinedCount + s.reservedSlots,
    };
  }

  /** The instant a reminder of `kind` is due (jobs.md § session-reminder). */
  reminderAt(kind: ReminderKind): Date {
    const { startTime, endTime, confirmationDeadline } = this.state;
    switch (kind) {
      case 'deadline_3h':
        return new Date(confirmationDeadline!.getTime() - 3 * HOUR_MS);
      case 'start_72h':
        return new Date(startTime!.getTime() - 72 * HOUR_MS);
      case 'start_24h':
        return new Date(startTime!.getTime() - 24 * HOUR_MS);
      case 'start_1h':
        return new Date(startTime!.getTime() - HOUR_MS);
      case 'attendance':
        return endTime!;
    }
  }

  /** The state to persist. */
  toState(): Readonly<SessionState> {
    return this.state;
  }

  /**
   * `PATCH /sessions/{id}` (sessions.md § PATCH). A draft takes any change,
   * and `publish` completes it. A published session takes regular changes
   * only.
   */
  update(
    patch: SessionPatch & { status?: 'open' },
    rules: SessionRules,
  ): SessionUpdate {
    const previousCover = this.state.coverPhotoPath;
    const { status, ...fields } = patch;
    let edit: { changed: Field[]; confirmed: boolean } | null = null;
    if (this.state.status === 'draft')
      this.change(fields, status === 'open', rules);
    else edit = this.edit(fields, status, rules);
    return {
      removedCover:
        previousCover !== null && previousCover !== this.state.coverPhotoPath
          ? previousCover
          : null,
      changed: edit !== null && edit.changed.length > 0,
      deadlineMoved: edit?.changed.includes('confirmationDeadline') ?? false,
      confirmed: edit?.confirmed ?? false,
    };
  }

  /** `DELETE /sessions/{id}`: drafts only. */
  checkDeletable(): void {
    if (this.state.status !== 'draft') throw new NotADraft();
  }

  /** `POST /uploads` with `purpose: session_cover`: a draft, or an editable session. */
  checkCoverUploadable(now: Date): void {
    if (this.state.status !== 'draft') this.checkEditable(now);
  }

  /**
   * `POST /sessions/{id}/reschedule` (UC-07): the replacement, `open` with
   * the host joined, and this session `rescheduled`. The replacement copies
   * this session's fields, `reserved_slots` included (sessions.md § POST /sessions/{id}/reschedule),
   * with `fields` applied as on a draft (`null` clears). Two fields aren't
   * copied: `confirmation_deadline` is the body's, else the default for the
   * new `start_time` (`defaultDeadline`), and `cover_photo_path` is
   * `cover`, the copy of this session's cover (or `null`), never the same
   * object. The replacement passes the full `open` validation. Nothing
   * changes when a rule fails.
   */
  reschedule(
    id: string,
    fields: SessionPatch,
    cover: string | null,
    rules: SessionRules,
  ): Session {
    // An already rescheduled session fails here too, under the row lock.
    if (!this.isBeforeStart(rules.now)) throw new SessionNotReschedulable();
    const next = merge<SessionState>(
      {
        ...this.state,
        id,
        status: 'open',
        cancelReason: null,
        joinedCount: 1,
        leftSinceDeadline: 0,
        deadlineOutcome: null,
        confirmationDeadline: null,
      },
      fields,
    );
    next.coverPhotoPath = cover;
    if (next.confirmationDeadline === null && next.startTime !== null)
      next.confirmationDeadline = defaultDeadline(next.startTime, rules.now);
    check(next, rules, 'publish');
    this.state.status = 'rescheduled';
    return new Session(next);
  }

  /** `POST /sessions/{id}/cancel` (UC-06 S-2). */
  cancel(reason: string, now: Date): void {
    if (!this.isBeforeStart(now)) throw new SessionNotCancellable();
    this.state.status = 'cancelled';
    this.state.cancelReason = reason;
  }

  /**
   * `session-confirmation-deadline` (jobs.md): confirms the session at its
   * minimum as of the deadline, or below it cancels it with `auto_cancel`
   * and otherwise leaves it `open` for the host. `null` when the job is
   * stale (`expectedAt` isn't the current deadline), the session is neither
   * `open` nor `confirmed`, or a run before already decided it.
   */
  resolveDeadline(expectedAt: Date): DeadlineTransition | null {
    if (expectedAt.getTime() !== this.state.confirmationDeadline!.getTime())
      return null;
    if (this.state.status === 'confirmed') return 'already_confirmed';
    if (this.state.status !== 'open' || this.state.deadlineOutcome !== null)
      return null;
    if (this.decideDeadline() === 'met') return 'confirmed';
    if (!this.state.autoCancel) return 'under_minimum';
    this.cancelUnderMinimum();
    return 'cancelled';
  }

  /**
   * `session-start` (jobs.md): a session still `open` at its start is
   * confirmed when the deadline job never decided it (the API was down, or
   * the job ran out of retries) and it had its minimum as of the deadline;
   * otherwise it's under the minimum and is cancelled. `null` when the job
   * is stale or the session isn't `open`.
   */
  resolveStart(expectedAt: Date): 'confirmed' | 'cancelled' | null {
    if (
      this.state.status !== 'open' ||
      expectedAt.getTime() !== this.state.startTime!.getTime()
    )
      return null;
    if (this.state.deadlineOutcome === null && this.decideDeadline() === 'met')
      return 'confirmed';
    this.cancelUnderMinimum();
    return 'cancelled';
  }

  /** Records whether the session had its minimum at the deadline, and confirms it if so. */
  private decideDeadline(): DeadlineOutcome {
    this.state.deadlineOutcome = this.hadMinimumAtDeadline
      ? 'met'
      : 'under_minimum';
    if (this.state.deadlineOutcome === 'met') this.state.status = 'confirmed';
    return this.state.deadlineOutcome;
  }

  /** Joined and reserved spots as of the deadline, against the minimum. */
  private get hadMinimumAtDeadline(): boolean {
    return (
      this.filled + this.state.leftSinceDeadline >= this.state.minParticipants!
    );
  }

  private cancelUnderMinimum(): void {
    this.state.status = 'cancelled';
    this.state.cancelReason = UNDER_MINIMUM;
  }

  /** `session-end` (jobs.md): `confirmed` → `finished`. `false` when stale or not `confirmed`. */
  finish(expectedAt: Date): boolean {
    if (
      this.state.status !== 'confirmed' ||
      expectedAt.getTime() !== this.state.endTime!.getTime()
    )
      return false;
    this.state.status = 'finished';
    return true;
  }

  /**
   * Whether a `session-reminder` of `kind` scheduled for `expectedAt` is
   * still due at `now` (jobs.md § session-reminder): not stale, at most 15
   * minutes late, and the session in the status the reminder needs.
   * `attendance` also needs a participant without a mark, which the job
   * reads.
   */
  isReminderDue(kind: ReminderKind, expectedAt: Date, now: Date): boolean {
    if (expectedAt.getTime() !== this.reminderAt(kind).getTime()) return false;
    if (now.getTime() - expectedAt.getTime() > REMINDER_LATENESS_MS)
      return false;
    const { status, deadlineOutcome } = this.state;
    if (kind === 'deadline_3h') return status === 'open';
    // session-end is due at the same instant and may run first.
    if (kind === 'attendance')
      return status === 'confirmed' || status === 'finished';
    // Under the minimum after its deadline: the deadline job may not have run
    // yet when start_1h is due at the same instant.
    const underMinimum =
      deadlineOutcome === 'under_minimum' ||
      (this.isPastDeadline(now) && !this.hadMinimumAtDeadline);
    return status === 'confirmed' || (status === 'open' && !underMinimum);
  }

  /**
   * `400 AREA_NOT_NEAR_PIN` unless `area_id` is among the areas nearest the
   * pin (`nearbyAreaIds`, from `AreaRepository.nearby`), or is the area
   * matched for the session's place (`place`, from Place Details) while the
   * pin is still on the place.
   */
  checkAreaNearPin(
    nearbyAreaIds: readonly number[],
    place: PlaceArea | null,
  ): void {
    const { areaId, placeId, location } = this.state;
    if (nearbyAreaIds.includes(areaId!)) return;
    if (
      place !== null &&
      place.placeId === placeId &&
      place.areaId === areaId &&
      metresBetween(place.location, location!) <= PLACE_PIN_TOLERANCE_M
    )
      return;
    throw new AreaNotNearPin();
  }

  /** `joined_count + reserved_slots`, the count against the minimum. */
  private get filled(): number {
    return this.state.joinedCount + this.state.reservedSlots;
  }

  /** The confirmation deadline has passed: a leave from now on counts as an absence (participation.md). */
  isPastDeadline(now: Date): boolean {
    return now >= this.state.confirmationDeadline!;
  }

  /** `open` or `confirmed`, and not started: the session can still be edited, cancelled or rescheduled. */
  isBeforeStart(now: Date): boolean {
    return (
      (this.state.status === 'open' || this.state.status === 'confirmed') &&
      now < this.state.startTime!
    );
  }

  private checkEditable(now: Date): void {
    if (!this.isBeforeStart(now)) throw new SessionNotEditable();
  }

  /**
   * A draft takes any change. Publishing (draft → `open`) adds the host to
   * the joined count, defaults the deadline and runs the full `open`
   * validation on the merged draft. Nothing changes when a rule fails.
   */
  private change(fields: SessionPatch, publish: boolean, rules: SessionRules) {
    const next = { ...this.state };
    // A draft whose start has passed has no times any more (me.md § GET
    // /me/sessions).
    if (next.startTime !== null && next.startTime <= rules.now) {
      next.startTime = null;
      next.endTime = null;
      next.confirmationDeadline = null;
    }
    merge(next, fields);
    if (publish) {
      next.status = 'open';
      next.joinedCount = 1;
      if (next.confirmationDeadline === null && next.startTime !== null)
        next.confirmationDeadline = defaultDeadline(next.startTime, rules.now);
    }
    check(next, rules, publish ? 'publish' : 'draft');
    this.state = next;
  }

  /**
   * An edit of a published session: the change classification table of
   * sessions.md § Published sessions. Fields sent with their current value
   * count as unchanged.
   */
  private edit(
    fields: SessionPatch,
    status: 'open' | undefined,
    rules: SessionRules,
  ): { changed: Field[]; confirmed: boolean } {
    this.checkEditable(rules.now);
    if (status !== undefined && status !== this.state.status)
      throw new ValidationFailed([
        {
          path: ['status'],
          code: 'custom',
          message: 'status can only be set on a draft',
        },
      ]);

    // `null` asks for the default, like on creation.
    if (fields.confirmationDeadline === null)
      fields = {
        ...fields,
        confirmationDeadline: defaultDeadline(this.state.startTime!, rules.now),
      };

    const changed = FIELDS.filter(
      (f) => fields[f] !== undefined && !same(fields[f]!, this.state[f]),
    );
    const feeType =
      fields.feeType !== undefined ? fields.feeType : this.state.feeType;
    const important = changed.filter((f) => {
      const before = this.state[f];
      const after = fields[f];
      switch (f) {
        case 'name':
        case 'description':
        case 'customCategory':
        case 'coverPhotoPath':
        case 'locationNote':
        case 'autoCancel':
          return false;
        // An earlier deadline closes joining and leaving without an absence
        // sooner than participants planned for.
        case 'confirmationDeadline':
          return (after as Date) < (before as Date);
        case 'maxParticipants':
          return (after as number) < (before as number);
        case 'feeAmount':
          return (after as number) > (before as number);
        case 'feeType':
          return after !== 'free';
        case 'minParticipants':
          return (
            (after as number) > (before as number) || feeType === 'split_total'
          );
        case 'reservedSlots':
          return (after as number) < (before as number);
        default:
          return true;
      }
    });
    if (important.length > 0)
      throw new ImportantChange(important.map((f) => FIELD_NAMES[f]));

    const deadlineChanged = changed.includes('confirmationDeadline');
    if (deadlineChanged && rules.now >= this.state.confirmationDeadline!)
      throw new DeadlinePassed();

    const next = merge({ ...this.state }, fields);
    check(next, rules, deadlineChanged ? 'edit_deadline' : 'edit');

    // After the deadline only regular edits can change the count against the
    // minimum (jobs.md § session-confirmation-deadline).
    const confirmed =
      next.status === 'open' &&
      rules.now >= next.confirmationDeadline! &&
      next.joinedCount + next.reservedSlots >= next.minParticipants!;
    if (confirmed) next.status = 'confirmed';
    this.state = next;
    return { changed, confirmed };
  }
}

/** Sets the fields `fields` defines on `state`. */
function merge<T extends SessionFields>(state: T, fields: SessionPatch): T {
  for (const f of FIELDS)
    if (fields[f] !== undefined)
      (state as unknown as Record<Field, unknown>)[f] = fields[f];
  return state;
}

/**
 * The rules beyond per-field formats, which the request schemas check.
 *
 * - `draft`: only the cross-field rules the table's check constraints
 *   enforce on drafts too, and that the category exists.
 * - `publish`: the full `open` validation (sessions.md § Validation for
 *   `status: "open"`).
 * - `edit` / `edit_deadline`: the same on a published session, without the
 *   clock rules on values the edit doesn't set: `start_time` can't change,
 *   and `now < confirmation_deadline` only applies to a new deadline.
 */
function check(
  s: Readonly<SessionState>,
  rules: SessionRules,
  scope: 'draft' | 'publish' | 'edit' | 'edit_deadline',
): void {
  const complete = scope !== 'draft';
  const issues: ValidationIssue[] = [];
  const fail = (field: Field, message: string) =>
    issues.push({ path: [FIELD_NAMES[field]], code: 'custom', message });

  if (complete)
    for (const field of REQUIRED)
      if (s[field] === null) fail(field, `${FIELD_NAMES[field]} is required`);

  const category =
    s.categoryId === null
      ? null
      : rules.categories.find((c) => c.id === s.categoryId);
  if (category === undefined)
    fail('categoryId', 'category_id is not a known category');
  if (complete && category) {
    if (category.slug === 'others' && s.customCategory === null)
      fail('customCategory', 'custom_category is required for others');
    if (category.slug !== 'others' && s.customCategory !== null)
      fail(
        'customCategory',
        'custom_category must be null unless the category is others',
      );
  }

  const startTooSoon =
    scope === 'publish' &&
    s.startTime !== null &&
    s.startTime.getTime() < rules.now.getTime() + HOUR_MS;
  if (startTooSoon)
    fail('startTime', 'start_time must be at least 1 hour from now');
  if (s.startTime !== null && s.endTime !== null && s.endTime <= s.startTime)
    fail('endTime', 'end_time must be after start_time');

  const deadline = s.confirmationDeadline;
  if (deadline !== null) {
    if (
      s.startTime !== null &&
      deadline.getTime() > s.startTime.getTime() - HOUR_MS
    )
      fail(
        'confirmationDeadline',
        'confirmation_deadline must be at least 1 hour before start_time',
      );
    // A start less than 1 h away leaves no future deadline; that issue is
    // reported on start_time only.
    else if (
      (scope === 'publish' || scope === 'edit_deadline') &&
      deadline <= rules.now &&
      !startTooSoon
    )
      fail(
        'confirmationDeadline',
        'confirmation_deadline must be in the future',
      );
  }

  if (s.feeType === 'free' && s.feeAmount !== 0)
    fail('feeAmount', 'fee_amount must be 0 for a free session');
  if (
    complete &&
    s.feeType !== null &&
    s.feeType !== 'free' &&
    s.feeAmount < MIN_FEE
  )
    fail('feeAmount', `fee_amount must be at least ${MIN_FEE}`);

  if (
    s.minParticipants !== null &&
    s.maxParticipants !== null &&
    s.minParticipants > s.maxParticipants
  )
    fail(
      'minParticipants',
      'min_participants must not exceed max_participants',
    );
  // The host takes a spot, also in a draft (the table checks
  // reserved_slots < max_participants); joined participants take theirs.
  if (
    s.maxParticipants !== null &&
    s.reservedSlots > s.maxParticipants - Math.max(s.joinedCount, 1)
  )
    fail(
      'reservedSlots',
      'reserved_slots must leave a spot for the host and every joined participant',
    );

  if (issues.length > 0) throw new ValidationFailed(issues);
}
