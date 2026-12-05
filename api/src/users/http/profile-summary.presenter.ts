import { z } from 'zod';
import type { UploadsService } from '../../uploads/uploads.service.js';

export interface ProfileSummaryRow {
  id: string;
  username: string;
  name: string;
  photo_path: string | null;
  is_friend: boolean;
}

/** [ProfileSummary](docs/backend/api/objects.md#profilesummary). */
export const profileSummarySchema = z
  .strictObject({
    id: z.uuid(),
    username: z.string(),
    name: z.string(),
    photo_path: z.string().nullable(),
    photo_url: z.string().nullable(),
    is_friend: z.boolean(),
  })
  .meta({ id: 'ProfileSummary' });

/** [ProfileSummary](docs/backend/api/objects.md#profilesummary): a person embedded in another object. */
export function presentProfileSummary(
  profile: ProfileSummaryRow,
  uploads: UploadsService,
): z.infer<typeof profileSummarySchema> {
  return {
    id: profile.id,
    username: profile.username,
    name: profile.name,
    photo_path: profile.photo_path,
    photo_url: profile.photo_path
      ? uploads.avatarUrl(profile.photo_path)
      : null,
    is_friend: profile.is_friend,
  };
}
