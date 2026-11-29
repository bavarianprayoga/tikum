/**
 * Base class of every expected error, with the HTTP status and stable `code`
 * from docs/backend/api/conventions.md § Error codes. `extra` holds the
 * additional body fields some codes define (e.g. `important_fields`).
 * Plain TypeScript, so the domain layer can extend it.
 */
export class DomainError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    message: string,
    readonly extra: Record<string, unknown> = {},
  ) {
    super(message);
    this.name = new.target.name;
  }
}

/** One entry of `issues` (docs/backend/api/conventions.md § Errors): a zod issue, or a domain rule in the same shape. */
export interface ValidationIssue {
  path: PropertyKey[];
  code: string;
  message: string;
}

/** `400 VALIDATION_FAILED` with every failing field, from the validation pipe or a domain rule. */
export class ValidationFailed extends DomainError {
  constructor(issues: readonly ValidationIssue[]) {
    super(400, 'VALIDATION_FAILED', 'Request validation failed', {
      issues: issues.map(({ path, code, message }) => ({
        path,
        code,
        message,
      })),
    });
  }
}
