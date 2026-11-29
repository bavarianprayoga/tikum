import {
  ArgumentsHost,
  Catch,
  ExceptionFilter,
  HttpException,
  Logger,
} from '@nestjs/common';
import type { Response } from 'express';
import { STATUS_CODES } from 'node:http';
import { DomainError } from './domain-error.js';

/**
 * Writes every error as `{ statusCode, error, code, message, ...extra }`
 * (docs/backend/api/conventions.md § Errors).
 */
@Catch()
export class AllExceptionsFilter implements ExceptionFilter {
  private readonly logger = new Logger(AllExceptionsFilter.name);

  catch(exception: unknown, host: ArgumentsHost): void {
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
      this.logger.error(
        exception instanceof Error ? exception.stack : String(exception),
      );
      status = 500;
      code = 'INTERNAL_ERROR';
      message = 'Internal server error';
    }

    host
      .switchToHttp()
      .getResponse<Response>()
      .status(status)
      .json({
        statusCode: status,
        error: STATUS_CODES[status],
        code,
        message,
        ...extra,
      });
  }
}
