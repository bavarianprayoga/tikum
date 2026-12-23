/**
 * The layers of the API (docs/backend/architecture.md § Module layout), from
 * the bottom up. A folder imports only from layers below its own; the files
 * directly in `src/` compose them. A new folder takes a place here.
 */
const LAYERS = [
  ['config'],
  ['common'],
  ['database'],
  ['auth'],
  ['jobs'],
  ['uploads'],
  ['reference'],
  ['read-models'],
  ['notifications'],
  ['sessions'],
  ['friends'],
  ['participants'],
  ['users'],
  ['chats'],
  ['home', 'safety'],
];

const folders = (layers) => `^src/(${layers.flat().join('|')})/`;

export default {
  forbidden: [
    ...LAYERS.flatMap((layer, i) =>
      layer.map((folder) => ({
        name: `${folder}-imports-only-lower-layers`,
        severity: 'error',
        from: { path: `^src/${folder}/` },
        to: {
          path: '^src/',
          pathNot: folders([...LAYERS.slice(0, i), folder]),
        },
      })),
    ),
    {
      name: 'folder-has-a-layer',
      comment: 'Add the folder to LAYERS in api/.dependency-cruiser.mjs.',
      severity: 'error',
      from: { path: '^src/[^/]+/', pathNot: folders(LAYERS) },
      to: {},
    },
    {
      name: 'only-http-imports-http',
      comment: 'Inside a module, http/ is the outermost layer.',
      severity: 'error',
      from: { path: '^src/[^/]+/(data|domain|infra)/' },
      to: { path: '^src/[^/]+/http/' },
    },
  ],
  options: {
    doNotFollow: { path: 'node_modules' },
    tsConfig: { fileName: 'tsconfig.json' },
    // Type-only imports count too.
    tsPreCompilationDeps: true,
  },
};
