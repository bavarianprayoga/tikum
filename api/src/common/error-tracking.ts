import {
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
