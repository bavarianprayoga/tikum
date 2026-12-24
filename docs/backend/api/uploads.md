# Uploads

Photos and videos go from the app straight to Supabase Storage, never through the API. The API issues a signed upload URL after checking that the caller may write to that location (thesis §3.3.4b). Buckets, limits and retention: [storage.md](../storage.md).

```mermaid
sequenceDiagram
    participant App
    participant API
    participant Storage as Supabase Storage
    App->>API: POST /v1/uploads {purpose, content_type, …}
    API->>API: authorise path, pick object name
    API->>Storage: createSignedUploadUrl(path)
    API-->>App: 201 {bucket, path, token, signed_url, expires_at}
    App->>Storage: photo uploadBinaryToSignedUrl(path, token, bytes), video streamed PUT to the same endpoint
    App->>API: PATCH /v1/me {photo_path} / POST /v1/sessions or PATCH /v1/sessions/{id} {cover_photo_path} / POST /v1/chats/{id}/messages {attachments}
    API->>Storage: verify the object exists
    API-->>App: 200 / 201
```

## `POST /uploads`

```json
{
  "purpose": "chat_media",
  "content_type": "video/mp4",
  "chat_room_id": "e4a2…",
  "message_id": "1b1e9b3a-0d6f-4f0e-9c8e-8b7e0b1c2d3e"
}
```

| `purpose` | Bucket | Extra fields | Authorisation | Object path |
| --- | --- | --- | --- | --- |
| `avatar` | `avatars` | — | Always (own folder) | `{user_id}/{uuid}.{ext}` |
| `session_cover` | `session-covers` | `session_id` | Caller hosts the session; it's a draft, or editable (`open`/`confirmed`, before start). An id no session has yet is allowed too: the client generated it for the session it's about to create ([sessions.md § POST /sessions](sessions.md#post-sessions)) | `{session_id}/{uuid}.{ext}` |
| `chat_media` | `chat-media` | `chat_room_id`, `message_id` (the client id of the message being composed) | Caller is a member; the room isn't archived; no block or declined request (as in sending) | `{chat_room_id}/{message_id}/{uuid}.{ext}` |

| `content_type` | Allowed for | Extension |
| --- | --- | --- |
| `image/jpeg` | all | `jpg` |
| `image/png` | all | `png` |
| `image/webp` | all | `webp` |
| `video/mp4` | `chat_media` | `mp4` |

The API picks the object name, so clients can't overwrite each other's files or choose misleading names. `upsert` is off.

**Response** `201`:

```json
{
  "bucket": "chat-media",
  "path": "e4a2…/1b1e9b3a…/77aa0c2e-….mp4",
  "token": "…",
  "signed_url": "http://127.0.0.1:54321/storage/v1/object/upload/sign/chat-media/e4a2…/…?token=…",
  "expires_at": "2026-11-14T12:05:00.000Z"
}
```

The URL is valid for 2 hours (fixed by Supabase, [createSignedUploadUrl](https://supabase.com/docs/reference/javascript/storage-from-createsigneduploadurl)). The app uploads a photo with `supabase.storage.from(bucket).uploadBinaryToSignedUrl(path, token, bytes)` ([Dart reference](https://pub.dev/documentation/supabase_flutter/latest/supabase_flutter/StorageFileApi/uploadBinaryToSignedUrl.html)), and a video as a raw `PUT` streamed from its file to the same `/object/upload/sign/{bucket}/{path}?token=` endpoint, so the whole video is never in memory ([frontend architecture.md § Uploads](../../frontend/architecture.md#uploads)). Both build that URL from the app's own Supabase URL, `path` and `token`: `signed_url` carries the API's `SUPABASE_URL`, `127.0.0.1` locally, which a phone can't reach. Size and type limits are enforced by the bucket configuration, so an oversized file fails at Storage, not at the API.

**Errors:** `403 NOT_HOST`, `404 NOT_FOUND` (room or session not visible), `409 SESSION_NOT_EDITABLE` (`session_cover` on a session that is neither a draft nor editable), `409 CHAT_ARCHIVED`, `403 MESSAGE_NOT_ALLOWED`, `403 MESSAGE_REQUEST_DECLINED`, `400 VALIDATION_FAILED` (unsupported `content_type` for the purpose, missing extra field), `502 UPSTREAM_UNAVAILABLE` (Storage timed out or couldn't be reached).

## Referencing an uploaded file

The `path` is then sent to the endpoint that records it: `photo_path` in `PATCH /me`, `cover_photo_path` in `POST /sessions` and `PATCH /sessions/{id}`, `attachments[].file_path` in `POST /chats/{id}/messages`. That endpoint checks that the path is under the caller's allowed prefix for that purpose and that the object exists. Otherwise it answers `400 INVALID_FILE_PATH`.

Uploaded objects that are never referenced are orphans. They're cleaned up by a periodic job ([storage.md § Retention](../storage.md#retention-and-cleanup)).
