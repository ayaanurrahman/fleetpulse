#!/usr/bin/env bash
set -eu

echo "▶ 1. Fixing Mosquitto file permissions..."
chmod 600 docker/mosquitto/config/passwd

echo "▶ 2. Fixing Promise typing in the MQTT integration test..."
cat > apps/ingest/src/ingest.test.ts <<'EOF'
import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import mqtt from 'mqtt';
import { startIngest } from './mqtt.js';
import { initDb, client as mongoClient, db } from './db.js';
import { execSync } from 'child_process';

describe('MQTT Ingest Integration', () => {
  let mqttClient: mqtt.MqttClient;

  beforeAll(async () => {
    // Ensure Docker is running
    execSync('docker compose up -d', { cwd: '../../' });
    await new Promise(r => setTimeout(r, 2000));
    
    await initDb();
    await db.collection('telemetry').deleteMany({}); // clean slate
    startIngest();
    mqttClient = mqtt.connect('mqtt://localhost:1883', { username: 'ingest', password: 'ingest-secret' });
  });

  afterAll(async () => {
    mqttClient.end();
    await mongoClient.close();
  });

  it('processes a valid message and writes to time-series DB', async () => {
    const payload = {
      orgId: 'org1', deviceId: 'device1', lat: 54.9, lng: 23.9,
      speed: 10, heading: 90, ignition: true, voltage: 12.6,
      timestamp: new Date().toISOString()
    };

    await new Promise<void>((resolve, reject) => {
      mqttClient.publish('fleet/org1/device1/telemetry', JSON.stringify(payload), (err) => {
        if (err) reject(err);
        else resolve();
      });
    });

    // Wait for the 250ms batch flush
    await new Promise(r => setTimeout(r, 500));

    const count = await db.collection('telemetry').countDocuments();
    expect(count).toBeGreaterThan(0);
    
    const doc = await db.collection('telemetry').findOne({ 'meta.deviceId': 'device1' });
    expect(doc).toBeTruthy();
    expect(doc?.speed).toBe(10);
  });
});
EOF

echo "▶ 3. Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Phase 3 Fix: Promise typing in MQTT integration test and file permissions"
fi

echo ""
echo "✅  Phase 3 successfully patched!"
echo "Run 'pnpm dev' and test the flow!"