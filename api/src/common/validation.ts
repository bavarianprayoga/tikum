import { StandardSchemaValidationPipe } from '@nestjs/common';
import { z } from 'zod';
import { ValidationFailed } from './domain-error.js';

/**
 * Validates every `@Body({ schema })`, `@Query({ schema })` and
 * `@Param(name, { schema })`. Every schema in the API is a zod schema, so the
 * Standard Schema issues are zod issues, which carry `code`.
 */
export const validationPipe = new StandardSchemaValidationPipe({
  exceptionFactory: (issues) =>
    new ValidationFailed(issues as readonly z.core.$ZodIssue[]),
});

/**
 * A UUID in a request, in any letter case, lowercased: Postgres returns ids
 * lowercase, and the API compares ids as strings (self checks, lock keys,
 * Storage paths). Every request schema takes UUIDs through this
 * (docs/backend/api/conventions.md § Identifiers).
 */
export const uuidSchema = z.uuid().toLowerCase();

/** A client-generated UUID v4 (a message id), lowercased as `uuidSchema`. */
export const uuidV4Schema = z.uuidv4().toLowerCase();
