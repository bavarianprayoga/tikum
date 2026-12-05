import type {
  CallHandler,
  ExecutionContext,
  NestInterceptor,
} from '@nestjs/common';
import type { Request, Response } from 'express';
import { map, type Observable } from 'rxjs';
import { z } from 'zod';

/** The metadata key of `@ApiResponse` (`DECORATORS.API_RESPONSE` in @nestjs/swagger, not exported). */
const API_RESPONSE = 'swagger/apiResponse';

/**
 * End-to-end tests only: checks every success response body against the
 * zod schema its route declares with `@ApiResponse({ status, standardSchema })`
 * for the status it answers, as JSON, the form clients receive. A mismatch, a
 * body without a declared schema, or a missing declared body throws, so the
 * request answers `500` and the error filter logs the route and the path of
 * each mismatch. Error responses are thrown, not returned, and aren't checked.
 */
export class ResponseSchemaInterceptor implements NestInterceptor {
  intercept(context: ExecutionContext, next: CallHandler): Observable<unknown> {
    const responses: Record<string, { standardSchema?: z.ZodType }> =
      Reflect.getMetadata(API_RESPONSE, context.getHandler()) ?? {};
    const http = context.switchToHttp();
    const request = http.getRequest<Request>();
    const response = http.getResponse<Response>();
    return next.handle().pipe(
      map((body: unknown) => {
        const status = response.statusCode;
        // GET /health answers 503 with a body; only success bodies are declared.
        if (status >= 300) return body;
        const route = `${request.method} ${request.originalUrl} → ${status}`;
        const schema = responses[status]?.standardSchema;
        if (body === undefined) {
          if (schema) throw new Error(`${route}: no body, but one is declared`);
          return body;
        }
        if (!schema)
          throw new Error(`${route}: a body, but no response schema declared`);
        const result = schema.safeParse(JSON.parse(JSON.stringify(body)));
        if (!result.success)
          throw new Error(
            `${route}: the body doesn't match the response schema\n${z.prettifyError(result.error)}`,
          );
        return body;
      }),
    );
  }
}
