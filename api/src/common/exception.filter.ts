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
import type { AuthUser } from '../auth/auth.decorators.js';
import { DomainError } from './domain-error.js';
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
    const response = http.getResponse<Response>();
    let status: number;
    let code: string;
    let message: string;
    let extra: Record<string, unknown> = {};

    if (exception instanceof DomainError) {
      ({ status, code, message, extra } = exception);
    } else if (exception instanceof HttpException) {
      // Errors raised by Nest itself, such as the 404 for an unknown route:
      // the code is the reason phrase, e.g. 404 → NOT_FOUND.
      status = exception.getStatus();
      code = STATUS_CODES[status]!.toUpperCase().replace(/[^A-Z0-9]+/g, '_');
      message = exception.message;
    } else {
      // The request's line in the request log has the same request id
      // (request-log.ts).
      const request = http.getRequest<Request & { user?: AuthUser }>();
      const requestId = String(response.getHeader('X-Request-Id'));
      this.logger.error(
        `${request.method} ${loggedPath(request)} user=${request.user?.id ?? '-'} request=${requestId}`,
        exception instanceof Error ? exception.stack : String(exception),
      );
      // The route's pattern, not the path, which can hold a user id. The
      // request id finds the rest in the log.
      const route = (request.route as { path: string } | undefined)?.path;
      captureException(exception, {
        tags: { route: `${request.method} ${route}`, request_id: requestId },
      });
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
