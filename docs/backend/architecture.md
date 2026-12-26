# Backend architecture

The Tikum API is a NestJS 12 application in TypeScript (ESM, Node 24). It's the only component that changes data (thesis §2.1.8). The app talks to it for every function except sign-in, receiving chat messages live, and uploading file bytes, which go to Supabase directly.

This page describes how the code is organised and why. The HTTP contract is in [api/](api/README.md), and the schema in [database.md](database.md).

## System context

```mermaid
flowchart LR
    App["Flutter app (Android)"]
    subgraph Supabase
        Auth["Auth"]
        DB[("Postgres + PostGIS<br/>schema public, pgboss")]
        Storage["Storage"]
        RT["Realtime"]
    end
    API["Tikum API (NestJS)"]
    FCM["Firebase Cloud Messaging"]
    Google["Google Places / Geocoding"]

    App -- "sign-in, token refresh" --> Auth
    App -- "HTTPS /v1, Bearer JWT" --> API
    App -- "signed upload" --> Storage
    RT -- "new messages (RLS)" --> App
    API -- "verify JWT (JWKS)" --> Auth
    API -- "SQL (Kysely), jobs (pg-boss)" --> DB
    API -- "signed URLs, existence checks, deletes" --> Storage
    API -- "push" --> FCM
    API -- "autocomplete, details, reverse geocode" --> Google
    DB -- "WAL" --> RT
    FCM --> App
```

Thesis §2.1.8 puts the API in the same region as the Supabase project, so each request's database round trips stay within the region. The test deployment doesn't yet: the API's server is in OCI `ap-batam-1` and the hosted project in Singapore (`ap-southeast-1`), about 4 ms apart ([Hosting](#hosting)).

## Layers

Thesis §3.3.2.5 places the class diagram (Gambar 3.21) in the **problem domain layer** of Tegarden et al. (2025). The code follows the same layering, so each layer of the design has an obvious place in the code:

| Tegarden layer | In Tikum | Code |
| --- | --- | --- |
| Human–computer interaction | The Flutter app ([frontend/architecture.md](../frontend/architecture.md)). On the API side, the HTTP interface: controllers, request schemas, response presenters. | `src/<module>/http/` |
| Problem domain | The classes of Gambar 3.21, with their attributes, derived attributes and operations | `src/<module>/domain/` |
| Data management | Data access and manipulation (DAM) classes: one repository per persistent class, mapping rows to domain objects and back with Kysely | `src/<module>/data/` |
| Physical architecture | NestJS modules and providers, and the adapters for Postgres, pg-boss, Supabase Storage, FCM and Google | `src/database/`, `src/jobs/`, `src/<module>/infra/` |

Between the HTTP interface and the domain sit **application services**, one class per module (`SessionService`, `ParticipationService`, …). Each public method serves one use case or function. It opens the transaction, loads domain objects through repositories, calls their operations, saves the result, and records side effects. The sequence diagrams (Gambar 3.13–3.20) show the domain objects' messages. The service is the code that sends them.

Dependency direction:

```text
http  ──▶  application service  ──▶  domain
                 │                     ▲
                 ▼                     │
           repositories / adapters ────┘   (implement ports, return domain objects)
```

- `domain/` imports nothing from NestJS, Kysely, pg-boss or any SDK. It's plain TypeScript and is unit-tested without a database. `pnpm --filter api lint` rejects a package import, or one from `data/`, `http/`, `infra/` or `database/`, in `domain/`.
- Services depend on repository classes and on ports (`JobScheduler`, `PushSender`, `ObjectStorage`, `AuthAdmin`, `PlacesProvider`, `ReverseGeocoder`) injected by Nest. Adapters implement the ports.
- Controllers only parse input, call one service method, and present the result.

## Domain model

| Thesis class | Class | Tables | Responsibilities |
| --- | --- | --- | --- |
| Pengguna | `Profile` | `profiles`, `user_interests` | Username rules, preferences, interests, home district. `acceptsMessagesFrom(permission, sender)` for `message_permission`, a plain function in `users/domain/profile.ts` (a block either way always refuses) that `ChatRoom.openDirect` applies. `canSeeFriends(visibility, viewer)` applies the same table to `friends_visibility`, plus the owner, for `GET /users/{id}/friends` and Profile's `can_see_friends`. |
| Kategori | `Category` | `categories` | Slug and label. `isOthers` (drives the activity field). |
| Sesi | `Session` | `sessions` | Derived attributes (`joinedCount`, `availableSlots`, `feePerPerson`). `checkRetry` (a reused client id is a retry or `SESSION_ID_CONFLICT`). `checkJoin`, `checkInvite`, `checkApprove`, `acceptsParticipants` (invitation validity), `admit` and `release` (a spot taken or freed, `release` reporting a rising share), `checkLeave`, `confirmBeforeLeave` (a late leave from a session at its minimum), `update` (a draft's fields, or an edit: regular changes are applied, an important one is refused), `cancel`, `reschedule`, `checkDeletable`, `checkCoverUploadable`, `resolveDeadline`, `attendanceWindowOpen`. The job transitions `resolveStart` and `finish`, and `reminderAt` and `isReminderDue` for reminders ([jobs.md § Idempotency](jobs.md#idempotency)). Draft completeness. |
| Keikutsertaan | `Participation` | `participations` | Membership: `join` (takes a spot of the session, the first time or again), `leave`, `leaveDeletedAccount`, and attendance marking (`markAttended`). |
| PermintaanBergabung | `JoinRequest` | `join_requests` | `approve` (returns the `Participation` it becomes) and `reject`, pending only. Joining deletes the request in the same statement (`ParticipationRepository.join`). Expiry at the deadline and on cancellation is a bulk update in `SessionRepository.expirePending`. |
| Undangan | `Invitation` | `invitations` | `isValidFor(session, now)`, and `respond(to, session, now, hasOtherPending)`, which applies the transition table of [participation.md](api/participation.md#patch-invitationsid): accept, decline, undo a decline, or expire when no longer valid. |
| RuangObrolan | `ChatRoom` | `chat_rooms` | Type rules, archiving, message request state. `openDirect` (the request status of a new direct room, or `MESSAGE_NOT_ALLOWED`), `otherThan` (the other person of a direct room), `checkSend(context)` (archived, block, declined request), `checkWritable`, `acceptOnReply`, `decide` (accept or decline, recipient only, pending only), `rename`, `checkAddMembers` (groups, ≤ 50). `isIncomingRequest` is also a plain function for presenters. |
| AnggotaObrolan | `ChatMember` | `chat_members` | Mute, `markReadAt`. |
| Pesan | `Message` | `messages` | Content rules (`text`: 1–4000 characters after trimming), `checkRetry` (a reused client id is a retry or `MESSAGE_ID_CONFLICT`), `unsend` (sender's text messages only, attachments included). Attachment rules: ≤ 10, `content` optional with attachments, a retry compares the attachments. |
| LampiranPesan | `MessageAttachment` | `message_attachments` | Media rules: video length, thumbnail. Composed into `Message`: never loaded or saved alone. |
| Notifikasi | `Notification` | `notifications` | No class: rows are created by `NotificationFactory`, `tabOf` and `TAB_TYPES` (`notifications/domain/notification.ts`) map types to tabs, marking read is a plain update in `NotificationRepository`, and `needs_action` and `refs` are computed in SQL against the current state by `NotificationQuery`, so the feed can filter and paginate on them. |
| Pertemanan | `Friendship` | `friendships` | `accept` (addressee only, pending only), `requestBy` (a `POST /friends` against the pair's existing row: unchanged, accepted back, or `ALREADY_FRIENDS`), `involves`, and `direction` relative to a viewer (`incoming`, `outgoing`; also a plain function for presenters). |
| Area | `Area` | `areas` | Kelurahan, kecamatan, city. Reference data. |

Method names are the English counterparts of the operations in Gambar 3.21. When the thesis diagram gains, loses or renames an operation, the class changes with it, and the other way round.

`Report` and `Block` are small classes in the `safety` module. Thesis §3.3.2.5 leaves them out of Gambar 3.21 because they aren't part of the eight use cases, not because they're designed differently.

### Rules live in the domain

Derived attributes (`/` in the class diagram) are getters computed from state, never stored:

```ts
export class Session {
  private constructor(private state: SessionState) {}

  static fromPersistence(state: SessionState): Session {
    return new Session(state);
  }

  get joinedCount(): number {
    return this.state.joinedCount;
  }

  get availableSlots(): number {
    const { maxParticipants, reservedSlots } = this.state;
    return Math.max(0, maxParticipants - this.joinedCount - reservedSlots);
  }

  checkJoin(caller: JoinContext, now: Date): 'joined' | 'pending' {
    // The same function answers `join_error` in the Session object.
    const error = joinError(this.state, caller, now);
    if (error) throw new JOIN_ERRORS[error]();
    return caller.invited || this.state.privacy !== 'request' ? 'joined' : 'pending';
  }

  update(patch: SessionPatch & { status?: 'open' }, rules: SessionRules): SessionUpdate {
    // a draft's fields, or an edit's regular and important changes (api/sessions.md § PATCH)
  }
}
```

The errors are `DomainError` subclasses carrying the HTTP status and `code` from [conventions.md § Error codes](api/conventions.md#error-codes). The domain doesn't know about HTTP otherwise: the exception filter reads the two fields.

### Repositories (data management layer)

A repository is a class per persistent domain class. It reads rows with Kysely, builds the domain object with `fromPersistence`, and writes the object's state back. It's the Data Mapper pattern ([Fowler](https://martinfowler.com/eaaCatalog/dataMapper.html)), which is what Tegarden's DAM classes describe: the domain classes stay unaware of the database, and the tables can differ from the classes (Tabel 3.17).

```ts
@Injectable()
export class SessionRepository {
  async findForUpdate(db: Executor, id: string): Promise<Session | null> {
    // Lock first, count after: a statement that waited for the lock keeps
    // the snapshot from before the wait in its subqueries.
    await db.selectFrom('sessions').select('id').where('id', '=', id).forUpdate().execute();
    const row = await db
      .selectFrom('sessions as s')
      .selectAll('s')
      .select((eb) => [
        eb.selectFrom('participations as p')
          .whereRef('p.session_id', '=', 's.id')
          .where('p.status', '=', 'joined')
          .select(eb.fn.countAll<number>().as('n'))
          .as('joined_count'),
        sql<number>`ST_Y(s.location::geometry)`.as('lat'),
        sql<number>`ST_X(s.location::geometry)`.as('lng'),
      ])
      .where('s.id', '=', id)
      .executeTakeFirst();
    return row ? Session.fromPersistence(toSessionState(row)) : null;
  }

  async update(db: Executor, session: Session): Promise<void> {
    await db.updateTable('sessions').set(toSessionRow(session)).where('id', '=', session.id).execute();
  }
}
```

Read endpoints that return many rows with computed fields (feeds, search, the chat list) use query classes in `data/` that select exactly what the presenter needs, in one SQL statement. They return read models, not domain objects. Loading full objects to render a list would cost one query per row. Values that follow from the row's own columns by a domain rule (`available_slots`, `fee_per_person`) are computed by the presenter with the domain's functions (`availableSlots`, `feePerPerson` in `sessions/domain/session.ts`), so the rule has one implementation.

## Module layout

The scaffold already has the module folders `chats`, `common`, `home`, `jobs`, `notifications`, `participants`, `sessions`, `uploads` and `users`. The full layout:

```text
api/src/
  main.ts                     bootstrap: global prefix, pipes, filters, shutdown hooks
  app.module.ts
  uploads.controller.ts       POST /uploads, above the modules that own its targets
  config/                     env schema (zod) and typed ConfigService access
  database/                   Kysely provider, pg Pool, generated database.types.ts, Executor type
  common/                     DomainError, exception filter, pagination, time (Asia/Jakarta), zod helpers
  auth/                       JwtAuthGuard, ProfileGuard, @CurrentUser(), @Public(), @AllowWithoutProfile()
  users/                      /me, GET /users (search), GET /users/{id}, interests, notification settings, device tokens, auth-user-delete
  friends/                    /friends, GET /users/suggestions
  safety/                     /blocks, /reports
  reference/                  /categories, /areas, /places (Google adapter)
  sessions/                   /sessions, search, drafts, edits, cancel, reschedule
  read-models/                SQL predicates and embedded objects shared by the modules' read models
  home/                       /home sections (query classes only)
  participants/               join, leave, requests, attendance, invitations
  chats/                      rooms, members, messages, message requests
  notifications/              feed, NotificationFactory (templates), FCM adapter
  uploads/                    buckets and object paths, Supabase Storage adapter, storage-orphans
  jobs/                       PgBoss lifecycle, JobScheduler port and adapter, worker registration

api/src/<module>/
  <module>.module.ts
  <module>.service.ts         application service
  http/                       controller(s), zod DTOs, presenters
  domain/                     domain classes, domain errors
  data/                       repositories, query classes, row ↔ domain mapping
  infra/                      adapters for external services (only where needed)
```

### Module layers

The folders of `src/` are layers. A folder imports only from the layers below its own, type-only imports included, so no two folders import each other. From the top down:

```text
src/*.ts          composition: AppModule, bootstrap, CLI, OpenAPI, POST /uploads
home, safety      neither imports the other
chats
users
participants
friends
sessions
notifications
read-models
reference
uploads
jobs
auth
database
common
config
```

`pnpm --filter api layers` (dependency-cruiser, in the `api` CI job) rejects an import that points up, a folder without a layer, and an import of `http/` from `data/`, `domain/` or `infra/`. The order is `LAYERS` in `api/.dependency-cruiser.mjs`. When a lower module needs something from a higher one, move the shared piece down into the layer both can import. Don't add an exception.

`read-models/` exists for that. A list endpoint is one SQL statement that joins the tables of several modules, so the modules share its parts: the friendship, block and privacy predicates (`visibility.ts`), the embedded SessionSummary and ProfileSummary objects with their columns and presenters (`session-summary.ts`, `profile-select.ts`, `profile-summary.ts`), and the chat list and unread rules (`chat-list.ts`).

A module exports its service and repositories when another module needs them. `SessionsModule` exports `SessionsService` and `SessionRepository`, and `ParticipantsModule` imports it: participants lock sessions through `SessionsService.lockAsHost` (`404` vs `403`) and `lockVisible`, read the response through `SessionsService.find` (the `SessionQuery` read model, so `my_participation_status` and `my_invitation` are current), and read the joined participants for `price_changed` through `SessionRepository.participantIds`. `SessionsModule` also provides and exports `InvitationRepository`: a reschedule writes `reschedule` invitations, and friend invitations go through the same `insertInvitations`, so `Invitation` and its repository sit in the lower module of the two. The domain classes use each other directly: `JoinRequest.approve`, `Participation.join` and `leave` and `Invitation.isValidFor` take the `Session`, which owns `available_slots`, the deadline and joinability. `FriendsModule` exports `FriendshipRepository`, and `ParticipantsModule` imports it for the accepted-friendship reads (`areFriends` for `friend_only`, `friendsAmong` for invitations). `ParticipationRepository` writes the session chat membership and the `joined_session` / `left_session` system messages, as `SessionRepository` does for the host on publishing. Circular module imports aren't allowed. A shared need moves down into the module both depend on ([NestJS: modules](https://docs.nestjs.com/modules)). `UploadsModule` is such a lower module: it owns the buckets, object paths and the `ObjectStorage` adapter, and `users` and `sessions` import it. `JobsModule` and `NotificationsModule` are lower modules too: `NotificationsModule` imports only `UploadsModule` and `JobsModule` (to queue `notification-delivery` and run its worker), and its feed query reads `sessions`, `profiles`, `participations`, `invitations` and `friendships` itself, reusing `isFriend`, the `sessionSummary` columns and the SessionSummary and ProfileSummary presenters from `read-models/` as plain functions. `users` and `friends` share the same way: `UserQuery` (search and Profile) reuses `profileRecord` from `MeQuery` for the counts `Me` and Profile have in common, `blockedEitherWay` and `sessionSummary` from `read-models/`, and `presentFriendship` from `friends/http/`, and both reuse `escapeLike` from `database/like.ts`; neither module imports the other. `UsersModule` imports `NotificationsModule` for `POST /me/password-changed`, and `ParticipantsModule`, which exports `ParticipantsService` for `DELETE /me`: `withdrawAccount` cancels the user's hosted sessions through `SessionsService.cancelLocked`, the body of `POST /sessions/{id}/cancel` (for a suspension or ban, `SessionsService.removeLocked` instead), and leaves their other sessions with the effects of a leave; `ProfileRepository.delete` then deletes the user's friendships, blocks, device tokens, settings, interests and notifications and anonymises the row, as `BlockRepository` writes outside its own table. The `AuthAdmin` port (`users/domain/`, Supabase adapter in `users/infra/`) soft-deletes the Auth user from the `auth-user-delete` job that `DELETE /me` queues, so `UsersModule` imports `JobsModule` to queue and run it, or bans it inside a ban's transaction ([social.md § Reviewing reports](api/social.md#reviewing-reports)). `UsersModule` also imports `SessionsModule` for `SessionQuery.listOfUser`, the Session read model behind `GET /users/{id}/sessions`. `FriendsModule` is listed before `UsersModule` in `AppModule`, so `GET /users/suggestions` is registered ahead of `GET /users/:id`. `SafetyModule` (`/blocks`, `/reports`) imports `FriendsModule`, to delete the pair's friendship through `FriendshipRepository` on a block, `SessionsModule`, to check a reported session's visibility through `SessionsService.find` and to remove one through `SessionsService.removeLocked`, `ChatsModule`, to remove a message through `ChatsService.removeMessage`, `UsersModule`, which exports `UsersService` for the suspension and ban of a report decision, and `NotificationsModule`, for the notices of `SafetyService.reviewReport`; none imports it back ([social.md § Reviewing reports](api/social.md#reviewing-reports)). Its `BlockRepository` writes the block's session effects on `participations` and `invitations` itself, as `ParticipationRepository` writes chat membership and `FriendshipRepository` turns the pair's message request into a chat when they become friends (`ChatsModule` imports `FriendsModule`, so not the other way round). The notification feed and `MeQuery` hide blocked actors with `blockedEitherWay`, the same plain function the user and friend queries use. `ChatsModule` (`/chats`) imports `FriendsModule` for `friendsAmong` (group members), `UploadsModule` for the presenters' URLs and chat media (checking attachment paths, signing their URLs, deleting an unsent message's files), `JobsModule` to queue and run `chat-message-push`, and `NotificationsModule`, whose `NotificationsService.push` sends the messages through the `PushSender` port and deletes the tokens FCM refuses, and reuses `isFriend`, `blockedEitherWay`, `sessionSummary` and the ProfileSummary and SessionSummary presenters from `read-models/`, `acceptsMessagesFrom` from `users/domain/profile.ts` and `NotFriends` from `sessions/domain/invitation.ts` as plain imports; only `SafetyModule` imports `ChatsModule`, which exports `ChatsService` for it and for `UploadsController` in `AppModule` (`chat_media` uploads). The chat list predicates (`listedIn`) and the unread rule (`unreadCount`, `hasUnread`) are plain functions in `read-models/chat-list.ts`: `ChatQuery` builds `GET /chats` and ChatRoom's `unread_count` from them, and `MeQuery` counts `unread_chat_count` and `message_request_count` with the same functions, so the badge and the list can't disagree. Chat writes take the room row (`ChatRoomRepository.findForUpdate`) as the last lock of the order, and never a session or participation lock after it. `HomeModule` (`GET /home`) has no repository: `HomeQuery` picks the ids of every section in one statement and reads those sessions with `SessionQuery.select`, so Home items are the same Session read model as `GET /sessions/{id}`. It imports `SessionsModule`, which exports `SessionQuery` for it and for `UsersModule`, and `UploadsModule` for the presenter's URLs; nothing imports `HomeModule`. Both Home and search (`SessionSearchQuery` in `sessions/`) share the candidate rules of `discoverable` and the origin of `viewerOrigin` in `session.query.ts`, and search reuses `escapeLike` from `database/like.ts`.

Job handlers live in the module that owns the data they change, not in `jobs/`: the session queues' handlers are `SessionJobsService` in `sessions/`. Sessions schedule jobs and the handlers need the session repository, so handlers in `jobs/` would make `jobs` and `sessions` import each other. Instead `JobsModule` imports no feature module, and `SessionJobsService` registers its workers with `JobsService.work()` from `onApplicationBootstrap`, after `JobsService.onModuleInit` has started pg-boss ([jobs.md § Setup](jobs.md#setup)). The delivery queues follow the same rule: `NotificationsService.deliver` handles `notification-delivery` in `notifications/`, and `ChatsService.pushMessage` handles `chat-message-push` in `chats/`. `UsersService` handles `auth-user-delete` in `users/`, and `UploadsService.removeOrphans` handles `storage-orphans` in `uploads/`, so `UploadsModule` imports `JobsModule`. `POST /uploads` authorises each purpose with the module that owns the target (`SessionsService.createCoverUpload`, `ChatsService.createMediaUpload`), so `UploadsController` is registered in `AppModule`, above both.

## Request lifecycle

```mermaid
sequenceDiagram
    participant C as Client
    participant G as JwtAuthGuard / ProfileGuard
    participant P as StandardSchemaValidationPipe
    participant Ctl as Controller
    participant S as Service
    participant F as Exception filter
    C->>G: POST /v1/sessions/{id}/join
    G->>G: verify JWT (JWKS), load profile
    G->>P: request
    P->>Ctl: validated DTO
    Ctl->>S: join(user, sessionId)
    S-->>Ctl: Session + view context
    Ctl-->>C: 200 presenter(Session)
    S--)F: DomainError (e.g. SessionFull)
    F-->>C: 409 {statusCode, error, code, message}
```

1. **Prefix.** `app.setGlobalPrefix('v1')`. Every route is under `/v1` ([NestJS: global prefix](https://docs.nestjs.com/faq/global-prefix)) except the invite link page `/s/{id}`, its category photos `/s/category/{file}` and the profile link page `/u/{id}` ([frontend/architecture.md § Invite links and deep links](../frontend/architecture.md#invite-links-and-deep-links)). A future `v2` would switch to URI versioning.
2. **Authentication.** `JwtAuthGuard`, registered as `APP_GUARD`, verifies the bearer token ([Authentication](#authentication)) and puts `{ id, email }` on the request. `@Public()` skips it (`GET /v1/health`) ([NestJS: guards](https://docs.nestjs.com/guards)).
3. **Profile.** `ProfileGuard`, also global and registered after `JwtAuthGuard` (global guards run in registration order), answers `403 PROFILE_REQUIRED` when the user has no `profiles` row, `401 UNAUTHENTICATED` when the row has `deleted_at` set, and `403 ACCOUNT_SUSPENDED` with `suspended_until` while that column is in the future ([social.md § Reviewing reports](api/social.md#reviewing-reports)). `@AllowWithoutProfile()` exempts `POST /me`, `GET /me` (which answers `404 PROFILE_NOT_FOUND` itself), `GET /categories` (onboarding picks interests first) and `GET /areas/districts` (`POST /me` takes `home_district_code`) from the first check only ([me.md](api/me.md#post-me)). The same statement reads `deleted_at` and `suspended_until` and records the request as activity: a data-modifying CTE sets the `last_seen_at` of a live profile that isn't suspended to `now()` when it's over a minute old, with no extra round trip ([me.md § Last seen](api/me.md#last-seen)). `@Public()` routes skip both guards.
4. **Validation.** NestJS's built-in `StandardSchemaValidationPipe`, registered as `APP_PIPE`, validates every parameter that declares a zod v4 schema: `@Body({ schema })`, `@Query({ schema })`, `@Param('id', { schema })`. The handler receives the schema's output (coercions, defaults, transforms) and the parameter type is `z.infer<typeof schema>`. Request schemas are strict (`z.strictObject`): unknown keys fail. Its `exceptionFactory` throws `ValidationFailed`, a `DomainError` carrying the zod issues ([NestJS: validation § Schema-based validation](https://docs.nestjs.com/application/validation#schema-based-validation), [Standard Schema](https://standardschema.dev/)).
5. **Controller → service.** One service call per handler. `@CurrentUser()` supplies the caller ([NestJS: custom decorators](https://docs.nestjs.com/custom-decorators)).
6. **Presenter.** Maps domain objects or read models to the snake_case JSON in [objects.md](api/objects.md), adding computed fields (`photo_url`, signed attachment URLs, `is_host`). Domain objects are never serialised directly.
7. **Errors.** A global exception filter (`APP_FILTER`) maps `DomainError` to the error body with its status, `code` and extra fields (`ValidationFailed` gives `400 VALIDATION_FAILED` with `issues`), Nest `HttpException`s to their status with a code derived from the reason phrase (`404 NOT_FOUND` for an unknown route, `400 BAD_REQUEST` for a malformed JSON body), and anything else to `500 INTERNAL_ERROR`, logged with the method, path (as in the request log), user id, request id and stack and without internal detail in the body ([NestJS: exception filters](https://docs.nestjs.com/exception-filters)).

Before all of these, an Express middleware registered first in `setupApp` (`common/request-log.ts`) gives the request its id, returned as `X-Request-Id` ([conventions.md § Request id](api/conventions.md#request-id)), and logs one line once the response is done or the client went away: method, path without the query string or a push token (`loggedPath`), status, duration, user id and request id. It skips `GET /v1/health`, which Docker's health check polls. Being Express middleware, it also sees the requests a guard or the router rejects. pg-boss's `warning` events (handler overruns, slow queries, backlogs, clock skew) are logged at `warn` with their message, `type` and `queue` (`JobsService`).

## Persistence

| Concern | Approach |
| --- | --- |
| Query builder | [Kysely](https://kysely.dev/) with `PostgresDialect` over one `pg.Pool`. Fully typed SQL; no runtime model layer. |
| Types | `Database` interface generated by kysely-codegen from the migrated schema ([database.md § Type generation](database.md#type-generation)). |
| Executor | Repository methods take `db: Executor` (`Kysely<Database> \| Transaction<Database>`) as the first argument. The service decides what runs in one transaction. No implicit transaction context. |
| Transactions | `db.transaction().execute(async (trx) => { … })`. Commits when the callback resolves, rolls back when it throws ([Kysely: transactions](https://kysely.dev/docs/category/transactions)). |
| Locking | `.forUpdate()` on the session row before any capacity check or status transition, in a statement of its own so the counts after it see what the transaction it waited for committed ([participation.md § Capacity](api/participation.md#capacity)). Lock order: session → participations → chat room ([conventions.md § Concurrency](api/conventions.md#concurrency)). |
| Pair lock | `lockPair(trx, a, b)` in `database/pair-lock.ts`: `pg_advisory_xact_lock` on the sorted pair of user ids, the key of [database.md § chat_rooms](database.md#chat_rooms). `POST /friends`, `POST /blocks` and `POST /reports` with `block_user` take it first in their transaction, before any read, so every pair-level operation runs one at a time per pair; a block can't commit between a friend request's block check and its insert. `POST /chats` with `type: direct` takes the same lock first, before its existence check and insert. `PATCH /friends/{id}` and `DELETE /friends/{id}` take it once they have read which pair the friendship is, then read the friendship again under it. It is taken before any session lock. |
| Target profile | A write that adds a row for another user reads that user's live profile (`deleted_at is null`) `FOR KEY SHARE`, in the lookup it runs anyway (the friend request, block, report and direct chat checks) or in the insert itself (`INSERT … SELECT … FROM profiles … FOR KEY SHARE` for invitations and group members, which run under a session or room lock and so lock only the rows the foreign key check locks). A statement that waits for a concurrent `DELETE /me` reads `deleted_at` again on the committed row and leaves the user out ([me.md § DELETE /me](api/me.md#delete-me)). |
| Report lock | `ReportRepository.lockTarget` in `safety/data/`: `pg_advisory_xact_lock` keyed on `hashtextextended('report:<reporter>:<type>:<target id>', 0)`, around the duplicate check and insert of `POST /reports`, after the pair lock. No unique index can express one `pending` report per reporter and target ([social.md § POST /reports](api/social.md#post-reports)). |
| PostGIS | `` sql`ST_SetSRID(ST_MakePoint(${lng}, ${lat}), 4326)::geography` `` to write; `ST_DWithin`, `ST_Distance` and the `<->` KNN operator to read ([Kysely: raw SQL](https://kysely.dev/docs/recipes/raw-sql), [PostGIS: geography](https://postgis.net/docs/using_postgis_dbmanagement.html#PostGIS_Geography)). |
| Pagination | Keyset on the sort columns plus `id`, e.g. `(sent_at, id) < ($1, $2)`. The cursor is an opaque base64url of those values ([conventions.md](api/conventions.md#collections-and-pagination)). |
| Role | The API connects as `postgres`, the table owner, so RLS doesn't apply to it ([database.md § RLS](database.md#row-level-security)). |

### Why not an ORM

| Option | Why not |
| --- | --- |
| TypeORM, MikroORM (Active Record or Unit of Work) | Domain classes would carry decorators and lazy relations, which ties the problem domain layer to the persistence library. PostGIS, `FOR UPDATE` on specific rows and keyset pagination fall back to raw SQL anyway. |
| Prisma | Generated client with its own query engine. No `SELECT … FOR UPDATE` in the query API, and PostGIS columns are `Unsupported`. |
| Drizzle | Close to Kysely, but its schema is defined in TypeScript, which competes with `supabase/migrations` as the source of truth. |

Kysely keeps SQL visible and typed, and leaves the object model to classes we write. Either way the class diagram stands: the thesis maps classes to tables (Tegarden), and how the DAM classes reach the tables is an implementation choice.

## Authentication

Supabase Auth issues the access tokens. The API only verifies them.

- **Algorithm.** Asymmetric JWT signing keys (ES256). The API never holds a signing secret ([Supabase: JWT signing keys](https://supabase.com/docs/guides/auth/signing-keys)).
- **Verification.** [`jose`](https://github.com/panva/jose): `createRemoteJWKSet(new URL('/auth/v1/.well-known/jwks.json', SUPABASE_URL))` and `jwtVerify(token, jwks, { issuer: `${SUPABASE_URL}/auth/v1`, audience: 'authenticated' })`. `jose` caches the key set and refetches it when a token carries an unknown `kid`, at most every 30 s (`cooldownDuration`), which covers key rotation without restarts. `AuthModule` loads the set at startup and reloads it in the background every 10 minutes (`reload()` on an unref'd timer, cleared on shutdown), so a key Supabase removed stays accepted for at most 10 minutes. The cached copy counts as current for 20 minutes (`cacheMaxAge`), so a request doesn't wait on the fetch: jose's default of 10 minutes made the first request after each idle spell fetch the set inline, 70–130 ms in production. A failed background reload keeps the current keys and logs a warning. Only after two in a row fail does a request fetch the set itself, and answer `502` if that fails too.
- **Failures.** A token that's missing, malformed, expired, signed by another key or for another issuer or audience answers `401 UNAUTHENTICATED`, also when its `kid` isn't in the key set after a successful refetch. When the key set can't be fetched (a 5 s timeout, a non-200 or unparseable response, a network error), the token can't be checked: the request answers `502 UPSTREAM_UNAVAILABLE`, not `401`, so a valid session isn't taken for an expired one.
- **Claims used.** `sub` (user id), `email`, `exp`. `role` must be `authenticated`. Anonymous sign-ins aren't enabled.
- **Not used.** Calling `GET /auth/v1/user` per request (a network round trip per call), and the legacy shared JWT secret (HS256).
- **Revocation.** A signed-out or deleted user's access token stays valid until `exp` (`jwt_expiry` = 3600 s in `supabase/config.jsonc`), because verification is offline. Account deletion ([me.md](api/me.md#delete-me)) sets `profiles.deleted_at`, and `ProfileGuard` answers `401 UNAUTHENTICATED` for a profile with `deleted_at` set, so the deleted user's remaining tokens stop working before they expire.

### Local signing keys

The local stack signs with the legacy HS256 secret unless it's given a key, and its JWKS endpoint is then empty. `supabase/config.jsonc` sets `auth.signing_keys_path` to `./signing_keys.json`, so each developer generates an ES256 key once ([Supabase CLI: gen signing-key](https://supabase.com/docs/reference/cli/supabase-gen-signing-key)):

```bash
echo '[]' > supabase/signing_keys.json
pnpm exec supabase gen signing-key --algorithm ES256 --append
pnpm exec supabase stop && pnpm supabase:start
```

With `signing_keys_path` set, CLI 3.4 writes the key into that file instead of printing it: it fails when the file is missing, and without `--append` it overwrites the existing keys (a non-interactive shell accepts the prompt). The file therefore starts as an empty JSON array. `supabase/signing_keys.json` is gitignored: each developer generates their own, and CI generates a throwaway one per run. With it, `{SUPABASE_URL}/auth/v1/.well-known/jwks.json` serves the public key and `JwtAuthGuard` verifies local tokens exactly as hosted ones. The step is part of the README's local setup.

## Side effects: notifications, push and jobs

| Effect | When | How |
| --- | --- | --- |
| Notification rows | Same transaction as the change | `NotificationFactory` builds the row's columns from the domain event; the repository inserts one row per recipient with `trx`. |
| Push | After commit, asynchronously | A `notification-delivery` / `chat-message-push` job is enqueued in the same transaction ([jobs.md](jobs.md#delivery-jobs)). FCM is never called inside a request. |
| Auth soft delete (`DELETE /me`) | After commit, asynchronously | An `auth-user-delete` job is enqueued in the same transaction and retried while Auth fails ([jobs.md](jobs.md#auth-user-delete)). |
| Scheduled work | Same transaction as the change | `JobScheduler.upsert(…, { db: fromKysely(trx) })` ([jobs.md](jobs.md#scheduling-inside-a-transaction)). |
| Storage deletes | After commit | Called after `execute()` resolves. A failure is logged and left to `storage-orphans` ([storage.md](storage.md#retention-and-cleanup)). |
| Google Places calls | Before the transaction | Results are validated and then written. |
| Auth ban (`review-report … ban`) | Inside the transaction | The one external call a transaction waits for, under the locks that make sure nobody else has reviewed the report ([social.md § Reviewing reports](api/social.md#reviewing-reports)). |

Every external call has a time limit: Google Places and Geocoding 3 s, the JWKS fetch 5 s ([§ Authentication](#authentication)), Supabase Storage and the Auth admin API 10 s each ([storage.md § Failures](storage.md#failures)). The database has its own limits ([database.md § Connections](database.md#connections)).

So a request either commits its state change together with its notifications and jobs, or none of them. A crash after commit loses nothing, because delivery is a queued job.

## Configuration

Node loads `api/.env` (`nest start --env-file .env`; the end-to-end Vitest config loads the same file). `@nestjs/config` reads only `process.env` (`ignoreEnvFile`) and validates it at startup against the zod schema in `src/config/env.ts`, passed as a Standard Schema through `validationSchema`. A missing or malformed variable stops the process before it listens. Code reads the validated values through `ConfigService<Env, true>` with `{ infer: true }` ([NestJS: configuration](https://docs.nestjs.com/techniques/configuration)).

| Variable | Required | Notes |
| --- | --- | --- |
| `PORT` | no | Default `3000`. |
| `DATABASE_URL` | yes | Session pooler or direct connection ([database.md § Connections](database.md#connections)). |
| `SUPABASE_URL` | yes | JWKS, issuer and Storage. |
| `SUPABASE_SECRET_KEY` | yes | Storage and Auth admin operations (account deletion). Server only. |
| `GOOGLE_MAPS_API_KEY` | yes | Places API (New) and Geocoding, restricted to those APIs and the server's IP ([reference-data.md](api/reference-data.md)). CI sets a placeholder: no test calls Google. |
| `FIREBASE_SERVICE_ACCOUNT` | yes | Service account JSON (the file's contents, not a path), for `firebase-admin`. Matches the `*firebase-adminsdk*.json` ignore rule if kept as a file locally. Parsed on the first push, so any non-empty value starts the API; delivery jobs then fail and retry ([notifications.md § Delivery](notifications.md#delivery)). CI sets a placeholder: no test calls Firebase. |
| `SENTRY_DSN` | no | The Sentry project errors go to ([Error tracking](#error-tracking)). Only `api/.env.production` sets it. |
| `NODE_ENV` | no | `production` disables `/v1/docs`, and names the environment in Sentry. The Docker image sets it. |

## Error tracking

With `SENTRY_DSN` set, the API sends unexpected errors to [Sentry](https://docs.sentry.io/platforms/javascript/guides/nestjs/) (`common/error-tracking.ts`), under the commit it runs (`SENTRY_RELEASE` in `compose.yaml`):

- what the exception filter answers with `500 INTERNAL_ERROR`, tagged with the route's pattern and the request id;
- every failed attempt of a job, tagged with its queue and job id;
- pg-boss's `error` events, at most one a minute, because every worker's poll fails while the database is down;
- an uncaught exception or unhandled rejection, before the process exits.

`DomainError`s and Nest's `HttpException`s are answers, not failures, and aren't sent. That's why the filter calls `captureException` itself: Sentry's `@SentryExceptionCaptured()` decorator would send every `DomainError`.

An event holds the stack trace and its tags, and no personal data beyond what an error's message contains: the SDK's default integrations, which add request bodies, headers, IP addresses, query strings and local variables, are off. The request id finds the user and the path in the [request log](#request-lifecycle). Tracing and log forwarding are off.

The Sentry project also has an uptime monitor, set up in Sentry itself: it requests `GET /v1/health` every minute and opens an issue after 3 failures in a row, which covers the case where the server is too broken to report anything.

## Hosting

The API runs as a Docker container on the team's arm64 Linux server, against the hosted Supabase project ([Decision record](#decision-record), row 12). The server deploys continuously: every two minutes it checks for a newer commit on `main` whose CI passed, applies that commit's migrations, then starts the image CI built for it ([README § API image (deployment)](../../README.md#api-image-deployment)). The project is on the Supabase free plan ([Supabase: pricing](https://supabase.com/pricing)):

| Limit | Value | Consequence |
| --- | --- | --- |
| Database size | 500 MB | |
| File storage | 1 GB | Chat media fills it quickly in real use ([open item](../README.md#open-items)). |
| Upload size | 50 MB per file | The `chat-media` bucket limit ([storage.md § Buckets](storage.md#buckets)). |
| Backups | None | The server makes its own every night and keeps two weeks ([README § Backups](../../README.md#backups)). |
| Inactivity | The project pauses after about a week without activity | Keep it active before the thesis defence, or upgrade for that month. The whole stack also runs locally. |

Hosted Auth settings that live only in the dashboard:

- **Confirm email** is on. The Confirm signup template shows the 6-digit code (`{{ .Token }}`, Email OTP Length 6) instead of a link, and the app takes the code on its sign-up page ([Supabase: email templates](https://supabase.com/docs/guides/auth/auth-email-templates)). Without confirmation, anyone could sign up with someone else's address before its owner, and Supabase would later link the owner's Google sign-in to that account by email ([Supabase: identity linking](https://supabase.com/docs/guides/auth/auth-identity-linking)).
- **Password rule**: Minimum password length 8, Password requirements Letters and digits: the app's sign-up rule, enforced by Auth on every sign-up and password change ([Supabase: password security](https://supabase.com/docs/guides/auth/password-security)). An account with an older, weaker password can still sign in. `minimum_password_length` and `password_requirements` in `supabase/config.jsonc` set the same locally.
- **Site URL and Redirect URLs** are both `tikum://auth-callback`, the app's link for password reset emails. Tikum has no website, so a link sent without its own redirect, or with one that isn't allowed, opens the app as well ([Supabase: redirect URLs](https://supabase.com/docs/guides/auth/redirect-urls)).
- **Custom SMTP** on a team Gmail account, because the built-in sender only delivers to members of the Supabase organisation ([Supabase: custom SMTP](https://supabase.com/docs/guides/auth/auth-smtp)). Gmail sends up to about 500 messages a day from a personal account.
- **Rate limit for sending emails** raised from 30 to 100 per hour, for usability-test sessions where many people sign up at once. Sign-up codes, resent codes and password resets share it, project-wide. Supabase also sends at most one sign-up or reset email per address per minute, which the app's Resend code countdown follows ([Supabase: rate limits](https://supabase.com/docs/guides/auth/rate-limits)).

The local stack keeps email confirmation off (`enable_confirmations` in `supabase/config.jsonc`), so a local sign-up starts a session at once, which the Bruno requests and the end-to-end tests rely on. It keeps every email in its mail testing UI (port 54324).

The container logs to the server's journald, so its logs survive the container a deploy replaces ([README § API image (deployment)](../../README.md#api-image-deployment)).

The API is public through Tailscale Funnel on port 10000. Funnel forwards each request with `X-Forwarded-For` set to the caller's address, replacing any value the caller sent, and the API trusts that header only from loopback and private-network addresses (`trust proxy` = `loopback, uniquelocal` in `app.setup.ts`, [Express: behind proxies](https://expressjs.com/en/guide/behind-proxies.html)). The per-address limit of [`POST /accounts/lookup`](api/me.md#post-accountslookup) keys on it.

## Testing

| Level | Scope | Runs against |
| --- | --- | --- |
| Unit (`*.spec.ts` next to the code) | Domain classes: join checks, change classification, fee shares, deadline resolution, transitions, push messages | Nothing: plain objects, `vitest run` |
| Integration (`test/integration/*.integration-spec.ts`, `pnpm --filter api test:integration`) | Repositories and services: SQL, locks, constraints, RLS, transactions, jobs enqueued | Local Supabase Postgres (`supabase db reset` before the run), connected through `DATABASE_URL` from `api/.env`. Each test runs in a transaction that's rolled back (`rolledBack` in `test/integration/database.ts`, a Kysely controlled transaction). The explicit `Executor` argument makes that possible. |
| End-to-end (`test/*.e2e-spec.ts`) | HTTP contract: status codes, error codes, JSON shape | The Nest app via supertest, with tokens from local Auth (users created through the Auth admin API) ([NestJS: testing](https://docs.nestjs.com/fundamentals/testing)) |

Concurrency rules get explicit tests: two parallel joins for the last spot, a join racing the deadline job, two deadline jobs for the same session.

CI (`.github/workflows/ci.yml`):

| Job | Steps |
| --- | --- |
| `api` | Lint, unit tests, build, Prettier check (`format:check`), OpenAPI document check. On a pull request, reports breaking changes to the document against the base branch ([OpenAPI](#openapi)) |
| `docker` | Builds the deployed image (`api/Dockerfile`) on an arm64 runner, like the server. On a push to `main`, pushes it to GHCR tagged with the commit, for the deploy ([README § API image (deployment)](../../README.md#api-image-deployment)) |
| `db` | Reserves the local stack's ports, so that no outgoing connection takes one before Supabase starts, generates a throwaway ES256 signing key, `supabase start` without the services the tests don't use (Realtime, imgproxy, PostgREST, Studio, …; Storage runs for the upload tests), writes `api/.env` from `supabase status -o env`, regenerates the database types and fails on a diff, runs integration and end-to-end tests. The CLI comes from the workspace's `supabase` dev dependency, so [supabase/setup-cli](https://github.com/supabase/setup-cli) isn't needed ([Supabase: managing environments](https://supabase.com/docs/guides/deployment/managing-environments)). |
| `app` | Passes when `app-analyze` (`flutter analyze`, `dart format` check) and `app-test` (`flutter test`, the test files split over three runners) pass, on the pinned Flutter version (3.50.1). Both are skipped on a pull request that changes nothing in `app/` or `ci.yml` |

A pull request that changes only `app/`, Markdown and `docs/` skips `api`, `docker` and `db`, unless the change is in `docs/backend/api`, which the unit tests read. A push to `main` runs every job.

The `db` job caches its database volume as `supabase start` leaves it, under a key of the day, `supabase/config.jsonc`, `supabase/seed.sql`, `supabase/migrations/` and `pnpm-lock.yaml` (which pins the CLI, and through it the Postgres image). The next run with the same key starts Postgres on that volume, and the CLI applies nothing. Any change to those files runs every migration from the first one. The day is part of the key because `realtime.messages` only has partitions for three days ahead.

## OpenAPI

Generated by `@nestjs/swagger` from the same zod schemas and served at `/v1/docs` (JSON: `/v1/docs-json`) outside production; `SwaggerModule.setup` runs in `setupApp` unless `NODE_ENV=production`, because guards don't protect those routes. The Swagger module reads the schemas passed to the parameter decorators' `schema` option for requests, and the `standardSchema` option of `@ApiOkResponse` / `@ApiCreatedResponse` on each handler for success response bodies. zod 4.2 and later implement the Standard JSON Schema extension (`~standard.jsonSchema`), so the conversion needs no extra library or `standardSchemaConverter` ([NestJS: OpenAPI § Standard Schema](https://docs.nestjs.com/openapi/introduction#standard-schema-zod-valibot)). Once an endpoint is implemented, the generated document is authoritative for its request shapes (bodies, query and path parameters).

Response schemas mirror [objects.md](api/objects.md) and the endpoint pages. Each shared object's schema sits next to its presenter (`categorySchema` in `category.presenter.ts`, `sessionSchema` in `session.presenter.ts`) and carries the object's name as its zod `id`, so the document lists the 14 objects under `components.schemas`. Route envelopes (`{ items, next_cursor }`, `{ items, total }`, the Places results) sit in the module's `.schemas.ts` next to the route's request schemas. They're plain strict objects: snake_case keys, documented-nullable fields `.nullable()` and always present, timestamps `z.iso.datetime({ precision: 3 })` ([conventions.md § Time](api/conventions.md#time)), enums with the documented values, no transforms. Routes answering `204` declare no body. Error bodies aren't described ([conventions.md § Errors](api/conventions.md#errors)).

Every presenter, and every handler that builds a response inline, returns `z.infer<typeof schema>`, so the build fails when a presenter and its schema disagree. The end-to-end tests register `ResponseSchemaInterceptor` (`api/test/response-schema.interceptor.ts`) on each app: it validates every success body, serialised as JSON, against the schema declared for the status the route answers, and fails the request (`500`, logged with the route and the path of each mismatch) when the body doesn't match, when a body has no declared schema, or when a declared body is missing. Production doesn't validate responses. The Markdown pages stay authoritative for meaning and rules: what a field means, side effects, transitions and error cases.

The document is committed as [docs/backend/api/openapi.json](api/openapi.json), so every contract change shows up in a pull request's diff. `pnpm --filter api openapi` regenerates it (`src/openapi.ts`): the script creates the Nest application without initialising it, so no database or Supabase project is needed, and passes placeholders for the environment, which the document doesn't depend on. CI checks it in two steps:

- The `api` job regenerates the document and fails when it differs from the committed one, like the database types check in `db`.
- On a pull request, [oasdiff](https://github.com/oasdiff/oasdiff) compares the base branch's document with the pull request's and reports breaking changes (a removed route, a parameter that became required, a narrower request schema, a removed or retyped response field) as annotations ([oasdiff-action](https://github.com/oasdiff/oasdiff-action)). They don't fail the job, because contract changes are deliberate and documented first. `review: false` keeps both documents in CI.

The check covers routes, parameters, request bodies, status codes and success response bodies.

A unit test (`src/openapi.spec.ts`) checks the Markdown pages against the committed document. [README.md](api/README.md) has to index each route under `/v1` once and link it to an existing heading. [objects.md](api/objects.md) has to have one section per schema under `components.schemas`; a section's example JSON has to have exactly the schema's fields at every depth, and its `| Field |` tables may name only fields of the schema or of a response that extends it (`next_session` on `GET /friends` items).

## Decision record

| # | Decision | Chosen | Rejected | Reason |
| --- | --- | --- | --- | --- |
| 1 | Framework | NestJS | Express alone, Fastify alone | Object-oriented module structure that maps to the class diagram (thesis §2.1.8). |
| 2 | Package manager | pnpm workspaces | npm, bun, deno | Strict dependency isolation, fast installs, workspace filtering. |
| 3 | Data access | Kysely + hand-written repositories (Data Mapper) | TypeORM, Prisma, Drizzle, MikroORM | [Why not an ORM](#why-not-an-orm). |
| 4 | Schema source | `supabase/migrations` (SQL) | ORM migrations, dashboard edits | One source of truth for local and hosted; RLS and PostGIS are plain SQL. |
| 5 | Validation | zod v4 via NestJS's built-in `StandardSchemaValidationPipe` | class-validator + class-transformer; nestjs-zod | One schema gives runtime validation, the TypeScript type and the OpenAPI schema. Cross-field rules (`min ≤ max`, deadline ≤ start − 1 h) are `superRefine` in the schema. nestjs-zod 5.x declares support for `@nestjs/common` 10 and 11 only; NestJS 12 validates Standard Schemas natively, so no adapter is needed. |
| 6 | Token verification | JWKS (ES256) with `jose` | Shared HS256 secret, `auth.getUser()` per request | No secret on the server; no network call per request; supports key rotation. |
| 7 | Jobs | pg-boss in the API process | BullMQ (Redis), Supabase cron | Thesis §2.1.8; transactional enqueue; no extra infrastructure. |
| 8 | Live chat | Supabase Realtime Postgres Changes | Own WebSocket gateway, Broadcast | Thesis §3.3.4a; RLS-based access; no server code ([realtime.md](realtime.md)). |
| 9 | Wire format | snake_case JSON, embedded objects, `/v1` prefix, cursor pagination, UTC timestamps | camelCase, ids only | Matches the database and Supabase payloads; fewer round trips for the app ([conventions.md](api/conventions.md)). |
| 10 | Business time zone | Asia/Jakarta for date-only inputs, cron and rendered text | The device's zone | Every session is in Greater Jakarta; a traveller's phone must not move "today" ([conventions.md § Time](api/conventions.md#time)). |
| 12 | Hosting | Docker container (`api/Dockerfile`, `compose.yaml`) on the project's arm64 Linux server, against the hosted Supabase project | Serverless functions | Needs a long-running Node process for pg-boss workers. Base image `node:24-trixie-slim`: Node.js supports glibc on arm64 as tier 1 and musl (Alpine) not at all on arm64 ([Node.js: platform list](https://github.com/nodejs/node/blob/v24.x/BUILDING.md#platform-list)). The server has no IPv6, so `DATABASE_URL` is the session pooler ([database.md § Connections](database.md#connections)). |
| 13 | Compiler | TypeScript 7 for `build`, `openapi`, `cli` and the image; TypeScript 6 for `nest start` | `nest build` | TypeScript 7 is native: the same JavaScript for a quarter of the CPU time and less memory. It has no API for the Nest CLI and dependency-cruiser yet, so `typescript` is `@typescript/typescript6` and `tsc` comes from `@typescript/native` ([TypeScript 7.0: side by side with 6.0](https://devblogs.microsoft.com/typescript/announcing-typescript-7-0/)). |

## References

- NestJS: [modules](https://docs.nestjs.com/modules), [providers](https://docs.nestjs.com/providers), [custom providers](https://docs.nestjs.com/fundamentals/custom-providers), [guards](https://docs.nestjs.com/guards), [pipes](https://docs.nestjs.com/pipes), [validation](https://docs.nestjs.com/application/validation), [exception filters](https://docs.nestjs.com/exception-filters), [custom decorators](https://docs.nestjs.com/custom-decorators), [configuration](https://docs.nestjs.com/techniques/configuration), [lifecycle events](https://docs.nestjs.com/fundamentals/lifecycle-events), [testing](https://docs.nestjs.com/fundamentals/testing), [OpenAPI](https://docs.nestjs.com/openapi/introduction)
- Kysely: [getting started](https://kysely.dev/docs/getting-started), [transactions](https://kysely.dev/docs/category/transactions), [raw SQL](https://kysely.dev/docs/recipes/raw-sql); [kysely-codegen](https://github.com/RobinBlomberg/kysely-codegen)
- zod v4: [documentation](https://zod.dev/), [error customisation](https://zod.dev/error-customization), [error formatting](https://zod.dev/error-formatting); [Standard Schema](https://standardschema.dev/)
- [jose](https://github.com/panva/jose)
- Supabase: [JWT signing keys](https://supabase.com/docs/guides/auth/signing-keys), [JWTs](https://supabase.com/docs/guides/auth/jwts), [connecting to Postgres](https://supabase.com/docs/guides/database/connecting-to-postgres)
- [pg-boss](https://pgboss.io/)
- Patterns: [Data Mapper](https://martinfowler.com/eaaCatalog/dataMapper.html) (Fowler, *Patterns of Enterprise Application Architecture*); Tegarden, Samuel, Lukyanenko, Dennis & Wixom (2025), *Systems Analysis and Design: An Object-Oriented Approach with UML*, 7th ed., Wiley (layers, DAM classes, class-to-table mapping)
