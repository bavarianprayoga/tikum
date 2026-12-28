import { ConfigService } from '@nestjs/config';
import { close, getClient } from '@sentry/nestjs';
import { initErrorTracking } from '../common/error-tracking.js';
import type { AppConfigService } from '../config/env.js';
import type { PushMessage, PushSender } from './domain/push.js';
import { NotificationsService } from './notifications.service.js';

describe('NotificationsService.push', () => {
  // A push FCM refused for any other reason was once dropped, and neither the
  // log nor Sentry said so.
  it('reports a code it does not retry, without failing the job', async () => {
    // Port 9 of the loopback address: nothing is listening.
    initErrorTracking(
      new ConfigService({
        SENTRY_DSN: 'http://key@127.0.0.1:9/1',
      }) as AppConfigService,
    );
    const reported: unknown[] = [];
    getClient()!.on('beforeSendEvent', (event) => {
      reported.push(event.exception!.values![0].value);
    });
    const sender: PushSender = {
      sendEach: () =>
        Promise.resolve([null, 'messaging/mismatched-credential']),
    };
    const unused = undefined as never;
    const service = new NotificationsService(
      unused,
      unused,
      unused,
      unused,
      sender,
      unused,
    );

    await service.push(['a', 'b'].map((token) => ({ token }) as PushMessage));
    await close(500);
    expect(reported).toEqual(['FCM answered messaging/mismatched-credential']);
  });
});
