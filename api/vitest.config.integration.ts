import { loadEnv } from 'vite';
import { defineConfig } from 'vitest/config';

export default defineConfig({
  resolve: { tsconfigPaths: true },
  test: {
    globals: true,
    root: './',
    include: ['test/integration/**/*.integration-spec.ts'],
    // Loads api/.env (all variables, not only VITE_*), as `nest start --env-file .env` does.
    env: loadEnv('', import.meta.dirname, ''),
  },
});
