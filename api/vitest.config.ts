import { defineConfig } from 'vitest/config';

export default defineConfig({
  // Resolves the path aliases declared in tsconfig.json, including the ones
  // added by `nest g library`. Requires Vite 8, which ships this option.
  resolve: { tsconfigPaths: true },
  test: {
    globals: true,
    root: './',
    include: ['**/*.spec.ts'],
    // The files in a worker share one module graph instead of importing Nest
    // and the API's modules again each, which was most of the CPU time. So a
    // spec undoes its spies, stubbed globals and fake timers.
    isolate: false,
    pool: 'threads',
  },
});
