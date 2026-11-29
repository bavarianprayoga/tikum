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
