import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    globals: true,
    include: ['**/*.spec.ts'],
    // A test that needs an earlier one fails sooner or later. Repeat an order
    // with the seed the run prints: --sequence.seed=<seed>.
    sequence: { shuffle: { tests: true } },
    // The files in a worker share one module graph instead of importing Nest
    // and the API's modules again each, which was most of the CPU time. So a
    // spec undoes its spies, stubbed globals and fake timers.
    isolate: false,
    pool: 'threads',
  },
});
