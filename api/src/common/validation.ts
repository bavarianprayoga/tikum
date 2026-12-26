import {
  StandardSchemaValidationPipe,
  type ArgumentMetadata,
} from '@nestjs/common';
import { z } from 'zod';
import { ValidationFailed } from './domain-error.js';

/** The path of the first string in `value` with a null character, or `undefined`. */
function nullCharacterPath(value: unknown): PropertyKey[] | undefined {
  if (typeof value === 'string') return value.includes('\0') ? [] : undefined;
  if (typeof value !== 'object' || value === null) return undefined;
  for (const [key, child] of Object.entries(value)) {
    const path = nullCharacterPath(child);
    if (path) return [Array.isArray(value) ? Number(key) : key, ...path];
  }
  return undefined;
}

/**
 * Also refuses a null character in any string that passed its schema:
 * Postgres `text` can't hold one, so the statement would fail.
 */
class ValidationPipe extends StandardSchemaValidationPipe {
  override async transform<T>(
    value: T,
    metadata: ArgumentMetadata,
  ): Promise<T> {
    const result = await super.transform(value, metadata);
    const path = metadata.schema && nullCharacterPath(result);
    if (path)
      throw new ValidationFailed([
        { path, code: 'custom', message: 'must not contain a null character' },
      ]);
    return result;
  }
}

/**
 * Validates every `@Body({ schema })`, `@Query({ schema })` and
 * `@Param(name, { schema })`. Every schema in the API is a zod schema, so the
 * Standard Schema issues are zod issues, which carry `code`.
 */
export const validationPipe = new ValidationPipe({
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

/** A client-generated UUID v4 (a message or session id), lowercased as `uuidSchema`. */
export const uuidV4Schema = z.uuidv4().toLowerCase();

/**
 * A name others see in lists, 1 to `max` characters. `trim` keeps zero-width
 * characters, the Hangul filler and the braille blank, and a name of only
 * those shows as nothing.
 */
export const nameSchema = (max: number) =>
  z
    .string()
    .trim()
    .min(1, { abort: true })
    .max(max)
    .refine(
      (value) =>
        /[^\s\p{Cc}\p{Cf}\p{Default_Ignorable_Code_Point}\u2800]/u.test(value),
      'must contain a visible character',
    );

/** A name or username to match: trimmed, one leading `@` ignored, then at least 2 characters. */
export const userQueryTextSchema = z
  .string()
  .trim()
  .transform((q) => q.replace(/^@/, ''))
  .pipe(z.string().min(2));

/** A number in a query string. An empty value fails instead of becoming 0 (`z.coerce.number()` alone turns '' into 0). */
export const queryNumber = (number: z.ZodType<number, number>) =>
  z.string().trim().min(1).pipe(z.coerce.number<string>().pipe(number));
