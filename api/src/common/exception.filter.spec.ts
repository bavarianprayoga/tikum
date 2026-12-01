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

function respond(exception: unknown) {
  const sent: { status?: number; body?: unknown } = {};
  const response = {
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
    new ExecutionContextHost([{}, response]),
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
    const sent = respond(new Error('connection to 10.0.0.5 refused'));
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
