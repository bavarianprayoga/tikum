import { Logger } from '@nestjs/common';
import type { NextFunction, Request, Response } from 'express';
import { randomUUID } from 'node:crypto';
import { performance } from 'node:perf_hooks';
import type { AuthUser } from '../auth/auth.decorators.js';

const logger = new Logger('HTTP');

/**
 * The path as the logs show it, without the FCM token of `DELETE
 * /me/device-token/{token}`: whoever has a device's token can register it
 * (me.md § PUT /me/device-token).
 */
export function loggedPath({ path }: Request): string {
  return path.replace(/(\/me\/device-token\/).+/i, '$1…');
}

/**
 * Gives every response an `X-Request-Id` and logs one line per request once
 * the response is done or the client went away (conventions.md § Request id).
 * The path is logged without the query string, which carries search text and
 * coordinates. `GET /v1/health` isn't logged: Docker's health check polls it.
 */
export function requestLog(
  request: Request & { user?: AuthUser },
  response: Response,
  next: NextFunction,
): void {
  const id = randomUUID();
  const { method, path } = request;
  const start = performance.now();
  response.setHeader('X-Request-Id', id);
  if (method !== 'GET' || path !== '/v1/health') {
    // 'close' follows 'finish', and also comes alone when the connection
    // closed before the response was written in full (Node.js: http § Event: 'close').
    response.on('close', () => {
      const duration = Math.round(performance.now() - start);
      const status = response.headersSent ? response.statusCode : '-';
      const line = `${method} ${loggedPath(request)} ${status} ${duration}ms user=${request.user?.id ?? '-'} request=${id}`;
      logger.log(
        response.writableFinished
          ? line
          : `${line} client closed before the response finished`,
      );
    });
  }
  next();
}
