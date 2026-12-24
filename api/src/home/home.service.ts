import { Injectable } from '@nestjs/common';
import { Kysely } from 'kysely';
import type { Database } from '../database/executor.js';
import type { DistrictRow } from '../reference/data/area.repository.js';
import type { SessionView, Viewer } from '../sessions/data/session.query.js';
import { HomeQuery } from './data/home.query.js';

export type HomeSectionKey =
  'recommended' | 'popular_nearby' | 'friends' | 'hosts_joined';

export interface Home {
  happeningNow: SessionView | null;
  /** The home district the distances start from; `null` with a location, or without any origin. */
  nearDistrict: DistrictRow | null;
  sections: { key: HomeSectionKey; items: SessionView[] }[];
}

/**
 * `GET /home` (sessions.md § GET /home): six reads, three chains of them in
 * parallel.
 */
@Injectable()
export class HomeService {
  constructor(
    private readonly db: Kysely<Database>,
    private readonly query: HomeQuery,
  ) {}

  async get(viewer: Viewer): Promise<Home> {
    const preferences = this.query.preferences(this.db, viewer.userId);
    const [{ home_district }, happeningNow, first, [friends, hostsJoined]] =
      await Promise.all([
        preferences,
        this.query.happeningNow(this.db, viewer),
        this.firstSections(viewer, preferences),
        // `hosts_joined` leaves out what `friends` shows.
        this.query.friends(this.db, viewer).then(
          async (friends) =>
            [
              friends,
              await this.query.hostsJoined(
                this.db,
                viewer,
                friends.map((s) => s.id),
              ),
            ] as const,
        ),
      ]);
    return {
      happeningNow,
      nearDistrict: viewer.origin === null ? home_district : null,
      sections: [
        ...first,
        { key: 'friends', items: friends },
        { key: 'hosts_joined', items: hostsJoined },
      ],
    };
  }

  /**
   * `recommended` then `popular_nearby` without its items when the caller
   * has interests, else `popular_nearby` alone. `recommended` is read
   * alongside the interests check: without interests it's empty and dropped.
   */
  private async firstSections(
    viewer: Viewer,
    preferences: Promise<{ has_interests: boolean }>,
  ): Promise<{ key: HomeSectionKey; items: SessionView[] }[]> {
    const [{ has_interests }, recommended] = await Promise.all([
      preferences,
      this.query.recommended(this.db, viewer),
    ]);
    if (!has_interests)
      return [
        {
          key: 'popular_nearby',
          items: await this.query.popularNearby(this.db, viewer),
        },
      ];
    return [
      { key: 'recommended', items: recommended },
      {
        key: 'popular_nearby',
        items: await this.query.popularNearby(
          this.db,
          viewer,
          recommended.map((s) => s.id),
        ),
      },
    ];
  }
}
