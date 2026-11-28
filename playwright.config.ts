import { defineConfig } from '@playwright/test';

export default defineConfig({
  testDir: './e2e',
  timeout: 60_000,
  expect: { timeout: 15000 },
  use: {
    baseURL: 'http://localhost:3000',
    trace: 'retain-on-failure',
  },
  webServer: [
    {
      // In CI, build the app first, then start it. Locally, use dev.
      command: process.env.CI 
        ? 'pnpm --filter @fleetpulse/web build && pnpm --filter @fleetpulse/web start' 
        : 'pnpm --filter @fleetpulse/web dev',
      url: 'http://localhost:3000',
      reuseExistingServer: !process.env.CI,
      timeout: 180_000, // 3 minutes to allow for Next.js build
    },
    {
      command: 'pnpm --filter @fleetpulse/ingest dev',
      url: 'http://localhost:9090/metrics',
      reuseExistingServer: !process.env.CI,
      timeout: 120_000,
    }
  ],
});
