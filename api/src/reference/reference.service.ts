import { Injectable } from '@nestjs/common';
import { Kysely } from 'kysely';
import type { Database } from '../database/executor.js';
import {
  CategoryRepository,
  type CategoryRow,
} from './data/category.repository.js';

@Injectable()
export class ReferenceService {
  constructor(
    private readonly db: Kysely<Database>,
    private readonly categories: CategoryRepository,
  ) {}

  listCategories(): Promise<CategoryRow[]> {
    return this.categories.list(this.db);
  }
}
