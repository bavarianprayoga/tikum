import { StandardSchemaValidationPipe } from '@nestjs/common';
import type { z } from 'zod';
import { DomainError } from './domain-error.js';

export class ValidationFailed extends DomainError {
  constructor(issues: readonly z.core.$ZodIssue[]) {
    super(400, 'VALIDATION_FAILED', 'Request validation failed', {
      issues: issues.map(({ path, code, message }) => ({
        path,
        code,
        message,
      })),
    });
  }
}

/**
 * Validates every `@Body({ schema })`, `@Query({ schema })` and
 * `@Param(name, { schema })`. Every schema in the API is a zod schema, so the
 * Standard Schema issues are zod issues, which carry `code`.
 */
export const validationPipe = new StandardSchemaValidationPipe({
  exceptionFactory: (issues) =>
    new ValidationFailed(issues as readonly z.core.$ZodIssue[]),
});
