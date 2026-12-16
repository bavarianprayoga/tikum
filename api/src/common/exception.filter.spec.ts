import { Logger } from '@nestjs/common';
import { ExecutionContextHost } from '@nestjs/core/helpers/execution-context-host.js';
import { z } from 'zod';
import { DomainError } from './domain-error.js';
import { AllExceptionsFilter } from './exception.filter.js';
import { validationPipe } from './validation.js';

class ImportantChange extends DomainError {
  constructor(fields: string[]) {
    super(409, 'IMPORTANT_CHANGE', 'The edit needs a new session.', {
      important_fields: fields,
    });
  }
}

function respond(exception: unknown, request: object = {}) {
  const sent: { status?: number; body?: unknown } = {};
  const response = {
    getHeader: (name: string) =>
      name === 'X-Request-Id'
        ? 'b3c1e0f2-1d2a-4c3b-9e8f-7a6b5c4d3e2f'
        : undefined,
    status(status: number) {
      sent.status = status;
      return this;
    },
    json(body: unknown) {
      sent.body = body;
    },
  };
  new AllExceptionsFilter().catch(
    exception,
    new ExecutionContextHost([request, response]),
  );
  return sent;
}

describe('AllExceptionsFilter', () => {
  it('writes a DomainError with its status, code and extra fields', () => {
    expect(respond(new ImportantChange(['start_time']))).toEqual({
      status: 409,
      body: {
        statusCode: 409,
        error: 'Conflict',
        code: 'IMPORTANT_CHANGE',
        message: 'The edit needs a new session.',
        important_fields: ['start_time'],
      },
    });
  });

  it('writes a failed validation as VALIDATION_FAILED with every zod issue', async () => {
    const schema = z.strictObject({
      min_participants: z.number().max(10),
      host: z.object({ username: z.string() }),
    });
    const error: unknown = await validationPipe
      .transform(
        { min_participants: 12, host: { username: 1 }, max_participant: 3 },
        { type: 'body', schema },
      )
      .catch((e: unknown) => e);

    expect(respond(error)).toEqual({
      status: 400,
      body: {
        statusCode: 400,
        error: 'Bad Request',
        code: 'VALIDATION_FAILED',
        message: 'Request validation failed',
        issues: [
          {
            path: ['min_participants'],
            code: 'too_big',
            message: expect.any(String),
          },
          {
            path: ['host', 'username'],
            code: 'invalid_type',
            message: expect.any(String),
          },
          { path: [], code: 'unrecognized_keys', message: expect.any(String) },
        ],
      },
    });
  });

  it('writes an unexpected error as INTERNAL_ERROR without its message', () => {
    const error = vi
      .spyOn(Logger.prototype, 'error')
      .mockImplementation(() => {});
    const sent = respond(new Error('connection to 10.0.0.5 refused'), {
      method: 'POST',
      path: '/v1/sessions/0b6f3c1e-8a2d-4c5e-9f10-2a3b4c5d6e7f/join',
      user: { id: '5d1e2f3a-4b5c-4d6e-8f70-8192a3b4c5d6', email: 'a@b.c' },
    });
    // The log line says which request failed, matching the request log.
    expect(error).toHaveBeenCalledWith(
      'POST /v1/sessions/0b6f3c1e-8a2d-4c5e-9f10-2a3b4c5d6e7f/join user=5d1e2f3a-4b5c-4d6e-8f70-8192a3b4c5d6 request=b3c1e0f2-1d2a-4c3b-9e8f-7a6b5c4d3e2f',
      expect.stringContaining('connection to 10.0.0.5 refused'),
    );
    error.mockRestore();
    expect(sent).toEqual({
      status: 500,
      body: {
        statusCode: 500,
        error: 'Internal Server Error',
        code: 'INTERNAL_ERROR',
        message: 'Internal server error',
      },
    });
  });
});
