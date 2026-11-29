import type { Kysely, Transaction } from 'kysely';
import type { Database } from './database.types.js';

/** What repository methods run their queries on: the shared instance, or the caller's transaction. */
export type Executor = Kysely<Database> | Transaction<Database>;
