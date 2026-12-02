import { defineConfig } from '@playwright/test';

export default defineConfig({
  timeout: 30_000,
  workers: 1,
  reporter: [['list']],
  use: { trace: 'retain-on-failure' },
  projects: [
    { name: 'e2e', testDir: './tests/e2e' },
    { name: 'smoke', testDir: './tests/smoke' },
    { name: 'a11y', testDir: './tests/a11y' },
    { name: 'e2e-suite', testDir: './tests/e2e-suite' },
  ],
});
