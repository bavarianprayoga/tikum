import {
  ArgumentsHost,
  Catch,
  ExceptionFilter,
  HttpException,
  Logger,
} from '@nestjs/common';
import { captureException } from '@sentry/nestjs';
import type { Request, Response } from 'express';
import { STATUS_CODES } from 'node:http';
import { DomainError, UpstreamUnavailable } from './domain-error.js';
import { captureOncePerMinute } from './error-tracking.js';
import { loggedPath } from './request-log.js';

/**
 * Writes every error as `{ statusCode, error, code, message, ...extra }`
 * (docs/backend/api/conventions.md § Errors).
 */
@Catch()
export class AllExceptionsFilter implements ExceptionFilter {
  private readonly logger = new Logger(AllExceptionsFilter.name);

  catch(exception: unknown, host: ArgumentsHost): void {
    const http = host.switchToHttp();
    const request = http.getRequest<Request & { user?: { id: string } }>();
    const response = http.getResponse<Response>();
    // The request's line in the request log has the same request id
    // (request-log.ts).
    const requestId = String(response.getHeader('X-Request-Id'));
    // The route's pattern, not the path, which can hold a user id. The
    // request id finds the rest in the log.
    const route = (request.route as { path: string } | undefined)?.path;
    const tags = {
      route: `${request.method} ${route}`,
      request_id: requestId,
    };
    let status: number;
    let code: string;
    let message: string;
    let extra: Record<string, unknown> = {};

    if (exception instanceof DomainError) {
      ({ status, code, message, extra } = exception);
      // The one domain error that is an outage and not an answer.
      if (exception instanceof UpstreamUnavailable)
        captureOncePerMinute(exception, { tags });
    } else if (exception instanceof HttpException) {
      // Errors raised by Nest itself, such as the 404 for an unknown route:
      // the code is the reason phrase, e.g. 404 → NOT_FOUND.
      status = exception.getStatus();
      code = STATUS_CODES[status]!.toUpperCase().replace(/[^A-Z0-9]+/g, '_');
      message = exception.message;
    } else {
      this.logger.error(
        `${request.method} ${loggedPath(request)} user=${request.user?.id ?? '-'} request=${requestId}`,
        exception instanceof Error ? exception.stack : String(exception),
      );
      captureException(exception, { tags });
      status = 500;
      code = 'INTERNAL_ERROR';
      message = 'Internal server error';
    }

    response.status(status).json({
      statusCode: status,
      error: STATUS_CODES[status],
      code,
      message,
      ...extra,
    });
  }
}
