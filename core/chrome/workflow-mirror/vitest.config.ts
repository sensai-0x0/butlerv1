import { defineConfig } from 'vitest/config';
import { WxtVitest } from 'wxt/testing/vitest-plugin';

export default defineConfig({
  plugins: [WxtVitest()],
  test: {
    include: ['src/**/*.test.ts'],
    exclude: ['tests/e2e/**', 'node_modules/**'],
    coverage: { provider: 'v8', reporter: ['text'], include: ['src/core/**', 'src/popup/labels.ts', 'src/contracts/bridge.ts', 'src/background/bridge.ts'] },
  },
});
