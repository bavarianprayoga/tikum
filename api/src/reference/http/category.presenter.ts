import { z } from 'zod';
import type { CategoryRow } from '../data/category.repository.js';

/** [Category](docs/backend/api/objects.md#category). */
export const categorySchema = z
  .strictObject({ id: z.int(), name: z.string(), slug: z.string() })
  .meta({ id: 'Category' });

/** [Category](docs/backend/api/objects.md#category). */
export function presentCategory(
  category: CategoryRow,
): z.infer<typeof categorySchema> {
  return { id: category.id, name: category.name, slug: category.slug };
}
