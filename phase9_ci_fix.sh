#!/usr/bin/env bash
set -eu

echo "▶ 1. Hardcoding the ACL file (cross-platform safe)..."
cat > docker/mosquitto/config/acl <<'EOF'
user ingest
topic read fleet/#
topic write fleet/#

pattern write fleet/%u/#
EOF

echo "▶ 2. Ensuring Mosquitto passwd has correct permissions..."
chmod 600 docker/mosquitto/config/passwd
# Commit the permission change to Git
git add docker/mosquitto/config/passwd
git update-index --chmod=+x docker/mosquitto/config/passwd || true

echo "▶ 3. Removing the 'docker compose up' from the test (CI will handle it)..."
# We strip out the execSync from the beforeAll block
sed -i '' '/execSync(.docker compose up -d., { cwd: ..\/..\/ });/d' apps/ingest/src/ingest.test.ts
# If on Linux, the above sed might fail, so we'll just overwrite the file cleanly
cat > apps/ingest/src/ingest.test.ts <<'EOF'
import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import mqtt from 'mqtt';
import { startIngest } from './mqtt.js';
import { initDb, client as mongoClient, db } from './db.js';
import { ObjectId } from 'mongodb';

describe('MQTT Ingest Integration', () => {
  let mqttClient: mqtt.MqttClient;
  let ingestServer: ReturnType<typeof startIngest>;
  const orgId = new ObjectId().toString();
  const deviceId = new ObjectId().toString();

  beforeAll(async () => {
    // Assume Docker is running (CI workflow handles this)
    await initDb();
    await db.collection('telemetry').deleteMany({}); 
    
    ingestServer = startIngest();
    mqttClient = mqtt.connect('mqtt://localhost:1883', { username: 'ingest', password: 'ingest-secret' });
    
    await new Promise(resolve => mqttClient.on('connect', resolve));
  }, 15000);

  afterAll(async () => {
    mqttClient.end();
    await mongoClient.close();
    ingestServer.stop();
  });

  it('processes a valid message and writes to time-series DB', async () => {
    const payload = {
      orgId,
      deviceId,
      lat: 54.9, 
      lng: 23.9,
      speed: 10, 
      heading: 90, 
      ignition: true, 
      voltage: 12.6,
      timestamp: new Date().toISOString()
    };

    await new Promise<void>((resolve, reject) => {
      mqttClient.publish(`fleet/${orgId}/${deviceId}/telemetry`, JSON.stringify(payload), (err) => {
        if (err) reject(err);
        else resolve();
      });
    });

    // Wait for the 250ms batch flush to hit MongoDB
    await new Promise(r => setTimeout(r, 800));

    const count = await db.collection('telemetry').countDocuments();
    expect(count).toBeGreaterThan(0);
    
    const doc = await db.collection('telemetry').findOne({ 'meta.deviceId': deviceId });
    expect(doc).toBeTruthy();
    expect(doc?.speed).toBe(10);
  });
});
EOF

echo "▶ 4. Updating CI workflow to start Docker BEFORE tests..."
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

      - name: Install Playwright Browsers
        run: pnpm exec playwright install chromium --with-deps

      - name: Run E2E Tests
        run: pnpm test:e2e
        env:
          MONGO_URL: mongodb://localhost:27017
          MQTT_URL: mqtt://localhost:1883
          JWT_SECRET: super-secret-access-token-key-change-in-prod
EOF

echo "▶ 5. Testing locally to ensure it still passes..."
# Make sure docker is running locally
docker compose up -d
sleep 3
pnpm test

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Fix: Cross-platform ACL, CI Docker startup order, and test isolation"
fi

echo ""
echo "✅  CI fixes applied. Push to GitHub to verify!"