# Storage

Supabase Storage holds profile photos, session covers and chat media (thesis §3.3.4b, Tabel 3.37). The database stores object paths in `profiles.photo_path`, `sessions.cover_photo_path`, `message_attachments.file_path` and `message_attachments.thumbnail_path`.

## Buckets

| Bucket | Contents | Path | Public | Size limit | MIME types |
| --- | --- | --- | --- | --- | --- |
| `avatars` | Profile photos | `{user_id}/{uuid}.{ext}` | yes | 5 MB | `image/jpeg`, `image/png`, `image/webp` |
| `session-covers` | Session cover photos | `{session_id}/{uuid}.{ext}` | yes | 10 MB | `image/jpeg`, `image/png`, `image/webp` |
| `chat-media` | Chat photos and videos | `{chat_room_id}/{message_id}/{uuid}.{ext}` | no | 50 MB | `image/jpeg`, `image/png`, `image/webp`, `video/mp4` |

Thesis Tabel 3.37 gives "Seluruh pengguna" read access to avatars and covers. Public buckets implement that without an API round trip per image. The object names are random UUIDs, so they can't be enumerated. Chat media is private and only reachable through signed URLs.

50 MB is the Supabase free plan's per-file ceiling ([architecture.md § Hosting](architecture.md#hosting)). The app downscales photos to 2048 px wide (profile photos to 640 px), refuses videos over 60 seconds and re-encodes the rest as 720p H.264 MP4 before upload, so real files are far smaller. A video still over 50 MB is refused in the app ([frontend architecture.md § Uploads](../frontend/architecture.md#uploads)). Retention is an [open item](../README.md#open-items).

Buckets are created by a migration, so local and hosted stay identical:

```sql
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('avatars', 'avatars', true, 5242880, array['image/jpeg','image/png','image/webp']),
  ('session-covers', 'session-covers', true, 10485760, array['image/jpeg','image/png','image/webp']),
  ('chat-media', 'chat-media', false, 52428800, array['image/jpeg','image/png','image/webp','video/mp4']);
```

([Supabase: buckets](https://supabase.com/docs/guides/storage/buckets/fundamentals), [file limits](https://supabase.com/docs/guides/storage/uploads/file-limits))

## Access control

- `storage.objects` has RLS enabled and Tikum adds **no policies**. The app can't list, read private objects, write or delete with its own key.
- The app writes only through signed upload URLs issued by the API ([uploads.md](api/uploads.md)); the API itself writes only the cover copy of a reschedule ([§ Retention](#retention-and-cleanup)). The signed token authorises exactly one path, without a policy ([Supabase: storage access control](https://supabase.com/docs/guides/storage/security/access-control)).
- The API uses `SUPABASE_SECRET_KEY` (server-only) for `createSignedUploadUrl`, `createSignedUrls`, `exists`, `copy` and `remove`, through [`@supabase/storage-js`](https://supabase.com/docs/reference/javascript/storage-from-upload) with the key in the `apikey` header ([Supabase: API keys](https://supabase.com/docs/guides/api/api-keys)). The adapter (`SupabaseObjectStorage`) implements the `ObjectStorage` port in `src/uploads/`.

## Failures

Each Storage call from the API gets 10 s: the client's `fetch` aborts with `AbortSignal.timeout` ([MDN](https://developer.mozilla.org/en-US/docs/Web/API/AbortSignal/timeout_static)), where Node's own waits up to 300 s. On a request path, a timeout or a network error answers `502 UPSTREAM_UNAVAILABLE` ([conventions.md § Error codes](api/conventions.md#error-codes)): the upload URL of `POST /uploads`, the existence checks of `PATCH /me`, `POST /sessions`, `PATCH /sessions/{id}` and `POST /chats/{id}/messages`, the cover copy of `POST /sessions/{id}/reschedule`, and the signed chat media URLs of the message, media and edit responses. Any other error Storage answers (a 4xx or 5xx; `exists` reads a missing object as not found) stays `500 INTERNAL_ERROR`. Deletes after a commit log the failure and leave the object to `storage-orphans`, which throws so pg-boss retries the run ([§ Retention](#retention-and-cleanup)). The Auth admin client (`SupabaseAuthAdmin`) has the same 10 s limit.

## Upload flow

1. `POST /v1/uploads` authorises the purpose and target, picks `{uuid}.{ext}`, and returns `{bucket, path, token}`, the token valid for 2 hours.
2. The app uploads the bytes to the signed URL: a photo with `uploadBinaryToSignedUrl(path, token, bytes)`, a video as a streamed `PUT` ([uploads.md](api/uploads.md)).
3. The app sends `path` to the endpoint that records it. That endpoint verifies the prefix and that the object exists before writing the row.

Chat attachments use the client-generated message id in the path, so files can be uploaded before the message exists. The message then references them in one `POST`. A new session's cover works the same way, with the client-generated session id.

## Reading files

| Bucket | URL returned by the API |
| --- | --- |
| `avatars`, `session-covers` | `photo_url` / `cover_photo_url`: `{SUPABASE_URL}/storage/v1/object/public/{bucket}/{path}`. Stable: a link names one file for good, so the app keeps the photo on the device ([architecture.md § Data freshness](../frontend/architecture.md#data-freshness)). |
| `chat-media` | `attachments[].url`: a signed URL from `createSignedUrls` (one batched call per response), valid 1 hour. The app caches by `file_path` and asks for the message again when a URL has expired. |

The app uploads avatars and covers with `Cache-Control: max-age=3600`, so Supabase's CDN can answer repeat downloads for an hour ([Supabase: Storage CDN](https://supabase.com/docs/guides/storage/cdn/fundamentals)); not longer, because the free plan doesn't clear a deleted file from the CDN ([Smart CDN](https://supabase.com/docs/guides/storage/cdn/smart-cdn) is on Pro and above).

Image transformations (resized thumbnails) are a paid Supabase feature and aren't used. The app downsizes before upload instead.

## Retention and cleanup

| Case | Handling |
| --- | --- |
| Avatar or cover replaced or removed | Old object deleted after the database commit. |
| Draft deleted | Its cover deleted after commit. |
| Account deleted | The avatar deleted after commit ([me.md § DELETE /me](api/me.md#delete-me)). |
| Session rescheduled | The old cover is copied to the new session's folder under the same object name (`{old_id}/{name}` → `{new_id}/{name}`) before the transaction, so each session owns its object and a later cover change on one never deletes the other's. A copy left unreferenced by a failed transaction goes to `storage-orphans`. |
| Message unsent or removed | Its attachment objects deleted after commit. |
| Upload never referenced (app crashed, user cancelled) | `storage-orphans` job, daily: deletes objects older than 24 h whose path isn't referenced by any row ([jobs.md](jobs.md#storage-orphans)). |
| Chat media of old sessions | [Open item](../README.md#open-items): how long photos and videos are kept. The 1 GB free-plan storage fills quickly with real use. |

Deleting from the database and from Storage can't be one transaction. The database change commits first, then the object is removed. A failed removal leaves an orphan for the cleanup job, never a row pointing at a missing file.
