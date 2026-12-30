import { loadEnv } from 'vite';
import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    globals: true,
    include: ['test/integration/**/*.integration-spec.ts'],
    // As in vitest.config.ts.
    sequence: { shuffle: { tests: true } },
    // Loads api/.env (all variables, not only VITE_*), as `nest start --env-file .env` does.
    env: loadEnv('', import.meta.dirname, ''),
  },
});
