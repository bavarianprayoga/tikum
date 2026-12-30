import { RequestMethod, type INestApplication } from '@nestjs/common';
import { ModulesContainer } from '@nestjs/core';
import { z } from 'zod';

type Verb = 'get' | 'post' | 'put' | 'patch' | 'delete';

/** One `@Body`, `@Query` or `@Param` of a route, with its request schema. */
export interface Input {
  in: 'body' | 'query' | 'param';
  /** The name of a path parameter. */
  name?: string;
  schema: z.ZodType;
}

export interface Route {
  verb: Verb;
  /** With the prefix and `:name` parameters, such as `/v1/sessions/:id`. */
  path: string;
  /** The name of the controller class and the method. */
  handler: string;
  inputs: Input[];
}

/** The parts of a zod schema's definition (`schema._zod.def`) that a check walks. */
export type Def = {
  type: string;
  shape?: Record<string, z.ZodType>;
  element?: z.ZodType;
  innerType?: z.ZodType;
  in?: z.ZodType;
  out?: z.ZodType;
  options?: z.ZodType[];
  values?: unknown[];
  entries?: Record<string, unknown>;
  format?: string;
  checks?: {
    _zod: { def: { check?: string; format?: string; maximum?: number } };
  }[];
};
export const defOf = (schema: z.ZodType) => schema._zod.def as unknown as Def;

/** The top-level fields of a route's query and body. */
export const fieldsOf = (route: Route): Record<string, z.ZodType> =>
  Object.assign({}, ...route.inputs.map((input) => shapeOf(input.schema)));

function shapeOf(schema: z.ZodType): Record<string, z.ZodType> {
  const def = defOf(schema);
  if (def.shape) return def.shape;
  return Object.assign(
    {},
    ...[def.innerType, def.in, ...(def.options ?? [])]
      .filter((inner) => inner !== undefined)
      .map(shapeOf),
  );
}

// What Nest's decorators leave on a controller (ROUTE_ARGS_METADATA and
// RouteParamtypes in @nestjs/common, not exported).
const ARGUMENTS = '__routeArguments__';
const KINDS: Record<string, Input['in']> = {
  3: 'body',
  4: 'query',
  5: 'param',
};

/** Every route of the running API, so a check over all of them covers the next one too. */
export function routes(app: INestApplication): Route[] {
  const controllers = [...app.get(ModulesContainer).values()].flatMap((m) =>
    [...m.controllers.values()].map((c) => c.metatype as { prototype: object }),
  );
  return controllers.flatMap((controller) =>
    Object.getOwnPropertyNames(controller.prototype).flatMap((method) => {
      if (method === 'constructor') return [];
      const handler = (controller.prototype as Record<string, object>)[method];
      const path = Reflect.getMetadata('path', handler) as string | undefined;
      if (path === undefined) return [];
      const base = Reflect.getMetadata('path', controller) as string;
      const full = `/${base}/${path}`.replace(/\/+/g, '/').replace(/\/$/, '');
      const inputs = Object.entries(
        (Reflect.getMetadata(ARGUMENTS, controller, method) ?? {}) as Record<
          string,
          { data?: string; schema?: z.ZodType }
        >,
      ).flatMap(([key, { data, schema }]): Input[] => {
        const kind = KINDS[key.split(':')[0]];
        return kind && schema ? [{ in: kind, name: data, schema }] : [];
      });
      return [
        {
          verb: RequestMethod[
            Reflect.getMetadata('method', handler) as number
          ].toLowerCase() as Verb,
          path: /^\/[su]\//.test(full) ? full : `/v1${full}`,
          handler: `${(controller as unknown as { name: string }).name}.${method}`,
          inputs,
        },
      ];
    }),
  );
}
