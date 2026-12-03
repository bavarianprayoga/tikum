import { Injectable } from '@nestjs/common';
import { sql, type RawBuilder } from 'kysely';
import type { Executor } from '../../database/executor.js';
import type { Bucket } from '../domain/object-storage.js';

/** The columns that reference each bucket's objects (docs/backend/storage.md). */
const REFERENCED: Record<Bucket, RawBuilder<unknown>> = {
  avatars: sql`exists (select 1 from profiles where photo_path = o.name)`,
  'session-covers': sql`exists (select 1 from sessions where cover_photo_path = o.name)`,
  'chat-media': sql`exists (
    select 1 from message_attachments
    where file_path = o.name or thumbnail_path = o.name
  )`,
};

/**
 * Reads `storage.objects`, Supabase Storage's table of the stored objects,
 * which the API's `postgres` role can read. It isn't in the generated
 * `Database` types (public schema only), hence the raw SQL. Objects are only
 * deleted through Storage (`ObjectStorage.remove`), never as rows here.
 */
@Injectable()
export class StorageObjectRepository {
  /** Paths of the objects in `bucket` created before `before` that no row references. */
  async unreferenced(
    db: Executor,
    bucket: Bucket,
    before: Date,
  ): Promise<string[]> {
    const { rows } = await sql<{ name: string }>`
      select o.name from storage.objects o
      where o.bucket_id = ${bucket}
        and o.created_at < ${before}
        and not ${REFERENCED[bucket]}
    `.execute(db);
    return rows.map((r) => r.name);
  }
}
