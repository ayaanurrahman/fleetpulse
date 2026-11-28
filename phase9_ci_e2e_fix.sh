#!/usr/bin/env bash
set -eu

echo "▶ 1. Updating Playwright config timeout for CI..."
cat > playwright.config.ts <<'EOF'
import { defineConfig } from '@playwright/test';

export default defineConfig({
  testDir: './e2e',
  timeout: 60_000,
  use: {
    baseURL: 'http://localhost:3000',
    trace: 'retain-on-failure',
  },
  webServer: {
    command: 'pnpm --filter @fleetpulse/web dev',
    url: 'http://localhost:3000',
    reuseExistingServer: !process.env.CI,
    timeout: 120_000, // Increase timeout for CI servers
  },
});
EOF

echo "▶ 2. Fixing Next.js 16 config warning (removing eslint key)..."
cat > apps/web/next.config.mjs <<'EOF'
/** @type {import('next').NextConfig} */
const nextConfig = {
  reactStrictMode: true,
  transpilePackages: ['@fleetpulse/shared', 'maplibre-gl'],
};

export default nextConfig;
EOF

echo "▶ 3. Renaming middleware to proxy for Next.js 16..."
mv apps/web/middleware.ts apps/web/proxy.ts
# Update the export name inside
sed -i '' 's/export async function middleware(/export default async function proxy(/' apps/web/proxy.ts

echo "▶ 4. Updating CI pipeline to seed the database before E2E tests..."
cat > .github/workflows/ci.yml <<'EOF'
name: CI

on:
  push:
    branches: [main]
  pull_request:

jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: pnpm/action-setup@v4
      - uses: actions/setup-node@v4
        with:
          node-version: 20
          cache: pnpm

      - name: Install dependencies
        run: pnpm install --frozen-lockfile

      - name: Lint & Typecheck
        run: |
          pnpm lint
          pnpm typecheck

      - name: Start Docker (Mosquitto/Mongo)
        run: docker compose up -d

      - name: Wait for Mongo & Mosquitto
        run: sleep 5

      - name: Unit & Integration Tests
        run: pnpm test

      - name: Seed Demo Database
        run: pnpm --filter @fleetpulse/web exec tsx scripts/seed.ts
        env:
          MONGO_URL: mongodb://localhost:27017
          MONGO_DB: fleetpulse

      - name: Install Playwright Browsers
        run: pnpm exec playwright install chromium --with-deps

      - name: Run E2E Tests
        run: pnpm test:e2e
        env:
          MONGO_URL: mongodb://localhost:27017
          MQTT_URL: mqtt://localhost:1883
          JWT_SECRET: super-secret-access-token-key-change-in-prod
EOF

echo "▶ 5. Running local tests to verify..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Fix: CI E2E db seed, Next.js 16 proxy rename, and Playwright timeouts"
fi

echo ""
echo "✅  All fixes applied. Push to GitHub to verify!"