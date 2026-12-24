import { Injectable } from '@nestjs/common';
import { Kysely } from 'kysely';
import type { Database } from '../database/executor.js';
import type { DistrictRow } from '../reference/data/area.repository.js';
import type { SessionView, Viewer } from '../sessions/data/session.query.js';
import { HomeQuery, type HomeSectionKey } from './data/home.query.js';

export interface Home {
  happeningNow: SessionView | null;
  /** The home district the distances start from; `null` with a location, or without any origin. */
  nearDistrict: DistrictRow | null;
  sections: { key: HomeSectionKey; items: SessionView[] }[];
}

/** `GET /home` (sessions.md § GET /home): two reads, in parallel. */
@Injectable()
export class HomeService {
  constructor(
    private readonly db: Kysely<Database>,
    private readonly query: HomeQuery,
  ) {}

  async get(viewer: Viewer): Promise<Home> {
    const [{ has_interests, home_district }, parts] = await Promise.all([
      this.query.preferences(this.db, viewer.userId),
      this.query.parts(this.db, viewer),
    ]);
    // Without interests there is no `recommended`, not an empty one.
    const keys: HomeSectionKey[] = [
      ...(has_interests ? (['recommended'] as const) : []),
      'popular_nearby',
      'friends',
      'hosts_joined',
    ];
    return {
      happeningNow: parts.happening_now[0] ?? null,
      nearDistrict: viewer.origin === null ? home_district : null,
      sections: keys.map((key) => ({ key, items: parts[key] })),
    };
  }
}
