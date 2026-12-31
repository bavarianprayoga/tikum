import { loadEnv } from 'vite';
import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    globals: true,
    include: ['**/*.e2e-spec.ts'],
    // As in vitest.config.ts.
    sequence: { shuffle: { tests: true } },
    // Each file boots the API with two pools of up to 10 connections (the
    // pg-boss workers poll every queue, 5 per delivery queue, so both fill).
    // Local Supabase allows 100 and its own services hold about 40 once
    // Storage has served uploads, so two files at a time stay under the
    // limit; one file per CPU core (vitest's default) doesn't on a
    // many-core machine.
    maxWorkers: 2,
    // As in vitest.config.ts: a worker imports AppModule once, not per file.
    // Each file still creates its own application.
    isolate: false,
    // Setup-heavy tests (discovery's search fixtures take about 2 s alone)
    // run several times slower while other files share the database.
    testTimeout: 15_000,
    // Loads api/.env (all variables, not only VITE_*), as `nest start --env-file .env` does.
    env: loadEnv('', import.meta.dirname, ''),
  },
});
