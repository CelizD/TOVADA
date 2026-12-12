import { defineConfig } from '@playwright/test';

const externalServer = process.env.TAVORA_E2E_DOCKER === '1';

export default defineConfig({
  testDir: 'tests/e2e',
  use: { baseURL: 'http://127.0.0.1:3000', screenshot: 'only-on-failure' },
  ...(externalServer
    ? {
        outputDir: 'test-results/docker',
        reporter: [
          ['list'],
          ['json', { outputFile: 'test-results/docker-report.json' }],
        ],
      }
    : {
        webServer: {
          command: 'node scripts/start-standalone.mjs',
          url: 'http://127.0.0.1:3000',
          reuseExistingServer: false,
          timeout: 120000,
        },
      }),
});
