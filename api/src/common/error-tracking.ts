import {
  captureException,
  contextLinesIntegration,
  dedupeIntegration,
  init,
  linkedErrorsIntegration,
  nodeContextIntegration,
  onUncaughtExceptionIntegration,
  onUnhandledRejectionIntegration,
} from '@sentry/nestjs';
import type { AppConfigService } from '../config/env.js';

/**
 * Sends unexpected errors to Sentry (docs/backend/architecture.md § Error
 * tracking): what `captureException` is called with, and what crashes the
 * process. Without `SENTRY_DSN` nothing is sent, and `captureException` does
 * nothing. The SDK reads the release from `SENTRY_RELEASE` (compose.yaml).
 */
export function initErrorTracking(config: AppConfigService): void {
  const dsn = config.get('SENTRY_DSN', { infer: true });
  if (!dsn) return;
  init({
    dsn,
    environment: config.get('NODE_ENV', { infer: true }) ?? 'development',
    // Instead of the SDK's defaults, which also collect request bodies, IP
    // addresses, query strings, breadcrumbs and the values of local
    // variables, and hook modules as they load.
    defaultIntegrations: false,
    enableRuntimeChannelInjection: false,
    includeServerName: false,
    integrations: [
      onUncaughtExceptionIntegration(),
      // The default, `warn`, would keep the process running after an
      // unhandled rejection; Node.js exits.
      onUnhandledRejectionIntegration({ mode: 'strict' }),
      contextLinesIntegration(),
      linkedErrorsIntegration(),
      nodeContextIntegration(),
      dedupeIntegration(),
    ],
  });
}

/** When each error message last went to Sentry through `captureOncePerMinute`. */
const sentAt = new Map<string, number>();

/**
 * `captureException`, at most once a minute per error message: during an
 * outage every request fails the same way, which would use up Sentry's
 * monthly quota. `dedupeIntegration` drops a repeat only when it follows the
 * same error with the same stack. For errors with a fixed set of messages,
 * since each one is remembered.
 */
export function captureOncePerMinute(
  error: Error,
  context?: Parameters<typeof captureException>[1],
): void {
  if (Date.now() - (sentAt.get(error.message) ?? 0) < 60_000) return;
  sentAt.set(error.message, Date.now());
  captureException(error, context);
}
