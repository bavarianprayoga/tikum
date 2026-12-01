import type { CategoryRow } from '../data/category.repository.js';

/** [Category](docs/backend/api/objects.md#category). */
export function presentCategory(category: CategoryRow) {
  return { id: category.id, name: category.name, slug: category.slug };
}
