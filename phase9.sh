#!/usr/bin/env bash
###############################################################################
# FleetPulse — Phase 9 bootstrap
# Load Testing, E2E, CI, and Final Documentation
###############################################################################

set -eu
set -o pipefail

if [ ! -d "apps/web" ]; then
  echo "✗ Error: Run this script from the root of the fleetpulse directory."
  exit 1
fi

echo "▶ 1. Installing Playwright browsers..."
# Ensure Playwright can actually run the E2E tests
pnpm exec playwright install chromium

echo "▶ 2. Building the Load Test Script..."
mkdir -p scripts
cat > scripts/load-test.ts <<'EOF'
import mqtt from 'mqtt';
import { MongoClient } from 'mongodb';

const mqttUrl = process.env.MQTT_URL || 'mqtt://localhost:1883';
const mongoUrl = process.env.MONGO_URL || 'mongodb://localhost:27017';
const NUM_DEVICES = 200;
const MSG_PER_SEC = 1;

async function run() {
  console.log(`▶ Starting Load Test: ${NUM_DEVICES} devices @ ${MSG_PER_SEC} msg/sec`);
  
  const client = mqtt.connect(mqttUrl, { username: 'ingest', password: 'ingest-secret' });
  await new Promise(resolve => client.on('connect', resolve));
  
  const mongo = new MongoClient(mongoUrl);
  await mongo.connect();
  const db = mongo.db('fleetpulse');

  // Create a test org if it doesn't exist
  let org = await db.collection('orgs').findOne({ name: 'Load Test Org' });
  if (!org) {
    const res = await db.collection('orgs').insertOne({ name: 'Load Test Org', createdAt: new Date() });
    org = { _id: res.insertedId };
  }

  const startTime = Date.now();
  let messagesSent = 0;

  const interval = setInterval(() => {
    for (let i = 0; i < NUM_DEVICES; i++) {
      const deviceId = `load-test-${i}`;
      const payload = {
        orgId: org!._id.toString(),
        deviceId,
        lat: 54.9 + (Math.random() - 0.5) * 0.1,
        lng: 23.9 + (Math.random() - 0.5) * 0.1,
        speed: 50 + (Math.random() * 20),
        heading: Math.random() * 360,
        ignition: true,
        voltage: 12.6,
        timestamp: new Date().toISOString()
      };
      client.publish(`fleet/${org!._id.toString()}/${deviceId}/telemetry`, JSON.stringify(payload));
      messagesSent++;
    }
  }, 1000 / MSG_PER_SEC);

  // Run for 15 seconds
  setTimeout(async () => {
    clearInterval(interval);
    client.end();
    
    const durationSec = (Date.now() - startTime) / 1000;
    console.log(`\n✅ Load Test Complete!`);
    console.log(`Sent ${messagesSent} messages over ${durationSec} seconds.`);
    console.log(`Rate: ${(messagesSent / durationSec).toFixed(0)} msg/sec`);
    console.log(`\nCheck the metrics endpoint to verify p95 latency:`);
    console.log(`curl localhost:9090/metrics`);
    
    await mongo.close();
    process.exit(0);
  }, 15000);
}

run().catch(console.error);
EOF

echo "▶ 3. Building the required Playwright E2E Test..."
cat > e2e/full-flow.spec.ts <<'EOF'
import { test, expect } from '@playwright/test';

test('Full flow: Login -> Map loads -> Alerts appear', async ({ page }) => {
  // 1. Login
  await page.goto('/login');
  await page.getByRole('button', { name: 'Try Demo' }).click();
  await expect(page).toHaveURL(/.*dashboard/);

  // 2. Check the Map loads
  const mapCanvas = page.locator('.maplibregl-canvas');
  await expect(mapCanvas).toBeVisible({ timeout: 10000 });

  // 3. Check for the Live Overview Cards
  await expect(page.getByText('Online')).toBeVisible();
  await expect(page.getByText('Avg Speed')).toBeVisible();

  // 4. Navigate to Alerts to verify the feed renders
  await page.getByRole('link', { name: 'Alerts' }).click();
  await expect(page.getByRole('heading', { name: 'Alerts' })).toBeVisible();
});
EOF

echo "▶ 4. Updating GitHub Actions CI..."
mkdir -p .github/workflows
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

      - name: Unit Tests
        run: pnpm test

      - name: Start Docker (Mosquitto/Mongo)
        run: docker compose up -d

      - name: Install Playwright Browsers
        run: pnpm exec playwright install chromium --with-deps

      - name: Run E2E Tests
        run: pnpm test:e2e
        env:
          MONGO_URL: mongodb://localhost:27017
          MQTT_URL: mqtt://localhost:1883
          JWT_SECRET: super-secret-access-token-key-change-in-prod
EOF

echo "▶ 5. Writing the complete README.md..."
cat > README.md <<'EOF'
# FleetPulse

Real-time IoT fleet dashboard built with Next.js 15/16, MapLibre GL, MQTT, and MongoDB Time-Series.

## Live Demo
**URL:** `https://your-deployed-url.com`  
**Login:** Click "Try Demo" on the login page.

## Architecture
```text
[Device Simulator] 
       │ (MQTT: fleet/{orgId}/{deviceId}/telemetry)
       ▼
[Mosquitto Broker] 
       │ (Authenticated via ACL)
       ▼
[Node.js Ingest Service] 
       ├─► Zod Validation
       ├─► Socket.io (Real-time UI updates)
       ├─► Rules Engine (Geofence, Overspeed, Offline)
       └─► MongoDB (Batched Time-Series writes every 250ms)
       ▼
[Next.js Web App] (MapLibre + Recharts)