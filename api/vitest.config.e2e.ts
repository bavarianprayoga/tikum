import { loadEnv } from 'vite';
import { defineConfig } from 'vitest/config';

export default defineConfig({
  resolve: { tsconfigPaths: true },
  test: {
    globals: true,
    root: './',
    include: ['**/*.e2e-spec.ts'],
    // Each file boots the API: two pools of up to 10 connections, and
    // pg-boss workers that poll every queue (5 per delivery queue). One file
    // per CPU core (vitest's default) exhausts local Supabase's 100
    // connections on a many-core machine, so files run four at a time.
    maxWorkers: 4,
    // Setup-heavy tests (discovery's search fixtures take about 2 s alone)
    // run several times slower while other files share the database.
    testTimeout: 15_000,
    // Loads api/.env (all variables, not only VITE_*), as `nest start --env-file .env` does.
    env: loadEnv('', import.meta.dirname, ''),
  },
});
