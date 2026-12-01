import { Injectable } from '@nestjs/common';
import { Kysely } from 'kysely';
import type { Database } from '../database/executor.js';
import type { SessionView, Viewer } from '../sessions/data/session.query.js';
import { HomeQuery } from './data/home.query.js';

export type HomeSectionKey =
  'recommended' | 'popular_nearby' | 'friends' | 'hosts_joined';

export interface Home {
  happeningNow: SessionView | null;
  sections: { key: HomeSectionKey; items: SessionView[] }[];
}

/** `GET /home` (sessions.md § GET /home): five reads, three of them in parallel. */
@Injectable()
export class HomeService {
  constructor(
    private readonly db: Kysely<Database>,
    private readonly query: HomeQuery,
  ) {}

  async get(viewer: Viewer): Promise<Home> {
    const [happeningNow, first, [friends, hostsJoined]] = await Promise.all([
      this.query.happeningNow(this.db, viewer),
      this.firstSection(viewer),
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
      sections: [
        first,
        { key: 'friends', items: friends },
        { key: 'hosts_joined', items: hostsJoined },
      ],
    };
  }

  /** `recommended` when the caller has interests, else `popular_nearby`. */
  private async firstSection(
    viewer: Viewer,
  ): Promise<{ key: HomeSectionKey; items: SessionView[] }> {
    return (await this.query.hasInterests(this.db, viewer.userId))
      ? {
          key: 'recommended',
          items: await this.query.recommended(this.db, viewer),
        }
      : {
          key: 'popular_nearby',
          items: await this.query.popularNearby(this.db, viewer),
        };
  }
}
