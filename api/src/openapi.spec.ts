/**
 * The Markdown contract against the committed OpenAPI document, which CI
 * regenerates from the code: the endpoint index lists exactly the routes
 * under `/v1`, and objects.md describes exactly the objects under
 * `components.schemas`.
 */
import { readFileSync } from 'node:fs';

interface Schema {
  $ref?: string;
  allOf?: Schema[];
  properties?: Record<string, Schema>;
  required?: string[];
  items?: Schema;
}

const docs = new URL('../../docs/backend/api/', import.meta.url);
const read = (file: string) => readFileSync(new URL(file, docs), 'utf8');
const openapi = JSON.parse(read('openapi.json')) as {
  paths: Record<string, Record<string, unknown>>;
  components: { schemas: Record<string, Schema> };
};
const { schemas } = openapi.components;

/** A nullable reference is `{ nullable, allOf: [{ $ref }] }`. */
function resolve(schema: Schema): Schema {
  if (schema.allOf) return resolve(schema.allOf[0]);
  if (schema.$ref) return schemas[schema.$ref.split('/').pop()!];
  return schema;
}

/** GitHub's anchors for the headings of a page, outside code blocks. */
function anchors(file: string) {
  return read(file)
    .split(/^```/m)
    .filter((_, i) => i % 2 === 0)
    .flatMap((text) => [...text.matchAll(/^#{1,6} (.+)$/gm)])
    .map(([, heading]) =>
      heading
        .toLowerCase()
        .replace(/[^\p{L}\p{N} _-]/gu, '')
        .replaceAll(' ', '-'),
    );
}

/** Where an example strays from its schema, at any depth: a required field missing or an unknown one. */
function strays(value: unknown, schema: Schema, at: string): string[] {
  const s = resolve(schema);
  if (Array.isArray(value))
    return value.flatMap((item, i) => strays(item, s.items!, `${at}[${i}]`));
  if (typeof value !== 'object' || value === null || !s.properties) return [];
  const properties = s.properties;
  // `required` is left out when every field is optional (Notification `refs`).
  return [
    ...(s.required ?? [])
      .filter((field) => !(field in value))
      .map((field) => `${at}: missing ${field}`),
    ...Object.entries(value).flatMap(([field, v]) =>
      field in properties
        ? strays(v, properties[field], `${at}.${field}`)
        : [`${at}: unknown ${field}`],
    ),
  ];
}

/**
 * The fields in the first column of a section's `| Field |` tables.
 * `attachments[].thumbnail_path` / `thumbnail_url` names
 * `attachments[].thumbnail_path` and `attachments[].thumbnail_url`.
 */
function tableFields(section: string) {
  const fields: string[] = [];
  for (const table of section.split(/^(?=\| Field \|)/m).slice(1)) {
    for (const row of table.split('\n').slice(2)) {
      if (!row.startsWith('|')) break;
      let parent = '';
      for (const [, name] of row.split('|')[1].matchAll(/`([^`]+)`/g)) {
        if (name.includes('.'))
          parent = name.slice(0, name.lastIndexOf('.') + 1);
        fields.push(name.includes('.') ? name : parent + name);
      }
    }
  }
  return fields;
}

/** Whether `path` (`attachments[].url`) names a property of `schema`. */
function hasField(schema: Schema, path: string) {
  let s: Schema | undefined = schema;
  for (const segment of path.split('.')) {
    s = s && resolve(s).properties?.[segment.replace(/\[\]$/, '')];
    if (s && segment.endsWith('[]')) s = resolve(s).items;
  }
  return s !== undefined;
}

/**
 * Response schemas that add fields to a shared object (`GET /friends` items:
 * Friendship with `next_session`). objects.md documents those fields with
 * the object.
 */
function extensions(name: string) {
  const fields = Object.keys(schemas[name].properties!);
  const found: Schema[] = [];
  const visit = (node: unknown) => {
    if (typeof node !== 'object' || node === null) return;
    const { properties } = node as Schema;
    if (properties && fields.every((field) => field in properties))
      found.push(node as Schema);
    Object.values(node).forEach(visit);
  };
  visit(openapi.paths);
  return found;
}

describe('docs/backend/api/README.md', () => {
  const rows = [
    ...read('README.md').matchAll(
      /^\| `([A-Z]+)` \| \[`([^`]+)`\]\(([\w-]+\.md)#([^)]+)\)/gm,
    ),
  ];

  it('indexes each route under /v1 once', () => {
    const routes = Object.entries(openapi.paths)
      .filter(([path]) => path.startsWith('/v1/'))
      .flatMap(([path, operations]) =>
        Object.keys(operations).map(
          (method) => `${method.toUpperCase()} ${path.slice('/v1'.length)}`,
        ),
      );
    expect(rows.map(([, method, path]) => `${method} ${path}`).sort()).toEqual(
      routes.sort(),
    );
  });

  it('links each route to its heading', () => {
    for (const [row, , , file, anchor] of rows)
      expect(anchors(file), row).toContain(anchor);
  });
});

describe('docs/backend/api/objects.md', () => {
  const sections = new Map(
    read('objects.md')
      .split(/^## /m)
      .slice(1)
      .map((section) => [section.slice(0, section.indexOf('\n')), section]),
  );

  it('has a section for each schema under components.schemas', () => {
    expect([...sections.keys()].sort()).toEqual(Object.keys(schemas).sort());
  });

  it.each(
    [...sections].flatMap(([name, section]) => {
      const example = /^```json\n([\s\S]*?)^```/m.exec(section);
      return example ? [[name, example[1]]] : [];
    }),
  )('%s example has the fields of its schema', (name, example) => {
    expect(strays(JSON.parse(example), schemas[name], name)).toEqual([]);
  });

  it.each([...sections])(
    '%s tables name fields of its schema',
    (name, section) => {
      const schemasOfName = [schemas[name], ...extensions(name)];
      const unknown = tableFields(section).filter(
        (field) => !schemasOfName.some((schema) => hasField(schema, field)),
      );
      expect(unknown).toEqual([]);
    },
  );
});
