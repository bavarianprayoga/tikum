import { Inject, Injectable } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import {
  cert,
  initializeApp,
  type AppErrorCode,
  type ServiceAccount,
} from 'firebase-admin/app';
import {
  getMessaging,
  type Messaging,
  type MessagingErrorCode,
} from 'firebase-admin/messaging';
import type { AppConfigService } from '../../config/env.js';
import {
  PushSender,
  type PushErrorCode,
  type PushMessage,
} from '../domain/push.js';

/** `sendEach` takes at most 500 messages per call (Firebase Admin SDK: send messages). */
const BATCH = 500;

/**
 * `PushSender` on the Firebase Admin SDK, HTTP v1 API
 * (docs/backend/notifications.md § Push). The app and its credential are
 * created on the first send, so any non-empty `FIREBASE_SERVICE_ACCOUNT`
 * starts the API, as `GOOGLE_MAPS_API_KEY` does.
 */
@Injectable()
export class FirebasePushSender extends PushSender {
  private readonly serviceAccount: string;
  private messaging: Messaging | null = null;

  constructor(@Inject(ConfigService) config: AppConfigService) {
    super();
    this.serviceAccount = config.get('FIREBASE_SERVICE_ACCOUNT', {
      infer: true,
    });
  }

  async sendEach(
    messages: readonly PushMessage[],
  ): Promise<(PushErrorCode | null)[]> {
    this.messaging ??= getMessaging(
      initializeApp({ credential: cert(this.parseServiceAccount()) }),
    );
    const codes: (PushErrorCode | null)[] = [];
    for (let i = 0; i < messages.length; i += BATCH) {
      const { responses } = await this.messaging.sendEach(
        messages.slice(i, i + BATCH).map((m) => ({
          token: m.token,
          notification: { title: m.title, body: m.body },
          data: m.data,
          android: {
            priority: m.priority,
            notification: {
              channelId: m.channelId,
              ...(m.tag !== null && { tag: m.tag }),
            },
          },
        })),
      );
      codes.push(
        ...responses.map((r) =>
          r.success
            ? null
            : (r.error!.code as
                `messaging/${MessagingErrorCode}` | `app/${AppErrorCode}`),
        ),
      );
    }
    return codes;
  }

  /**
   * The variable holds the JSON itself: `cert` would read a string as a
   * file path. `JSON.parse`'s message quotes the input, which holds the
   * private key, so it isn't passed on.
   */
  private parseServiceAccount(): ServiceAccount {
    try {
      return JSON.parse(this.serviceAccount) as ServiceAccount;
    } catch {
      throw new Error('FIREBASE_SERVICE_ACCOUNT is not JSON');
    }
  }
}
