import { defineConfig } from 'vitest/config';
import { WxtVitest } from 'wxt/testing/vitest-plugin';

export default defineConfig({
  plugins: [WxtVitest()],
  test: {
    include: ['src/**/*.test.{ts,tsx}', 'tests/unit/**/*.test.{ts,tsx}'],
    exclude: ['tests/e2e/**', 'tests/smoke/**', 'tests/a11y/**', 'tests/e2e-suite/**', 'node_modules/**'],
    setupFiles: ['./tests/unit/setup.ts'],
    clearMocks: true,
    restoreMocks: true,
    coverage: {
      provider: 'v8',
      reporter: ['text'],
      include: ['src/core/**', 'src/popup/labels.ts', 'src/contracts/**', 'src/background/bridge.ts'],
    },
  },
});
