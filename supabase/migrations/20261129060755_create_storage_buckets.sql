-- Storage buckets (docs/backend/storage.md § Buckets). storage.objects keeps
-- RLS on with no policies: writes go through signed upload URLs issued by the
-- API, reads of public buckets through their public URLs.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('avatars', 'avatars', true, 5242880, array['image/jpeg', 'image/png', 'image/webp']),
  ('session-covers', 'session-covers', true, 10485760, array['image/jpeg', 'image/png', 'image/webp']),
  ('chat-media', 'chat-media', false, 52428800, array['image/jpeg', 'image/png', 'image/webp', 'video/mp4']);
