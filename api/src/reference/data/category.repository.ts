import { Injectable } from '@nestjs/common';
import type { Executor } from '../../database/executor.js';

export interface CategoryRow {
  id: number;
  name: string;
  slug: string;
}

@Injectable()
export class CategoryRepository {
  /** Every category in id order, which is the order of design decision 1.1. */
  list(db: Executor): Promise<CategoryRow[]> {
    return db
      .selectFrom('categories')
      .select(['id', 'name', 'slug'])
      .orderBy('id')
      .execute();
  }
}
