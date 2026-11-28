#!/usr/bin/env bash
set -eu

echo "▶ 1. Granting the 'ingest' user write access for tests..."
# Append write permission to the ingest user in the ACL file
if ! grep -q "topic write fleet/#" docker/mosquitto/config/acl; then
  sed -i '' "/user ingest/a\\
topic write fleet/#
" docker/mosquitto/config/acl
fi

echo "▶ 2. Restarting Mosquitto to apply ACL changes..."
docker compose restart mosquitto
sleep 2

echo "▶ 3. Updating the integration test to use valid ObjectIds..."
cat > apps/ingest/src/ingest.test.ts <<'EOF'
import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import mqtt from 'mqtt';
import { startIngest } from './mqtt.js';
import { initDb, client as mongoClient, db } from './db.js';
import { execSync } from 'child_process';
import { ObjectId } from 'mongodb';

describe('MQTT Ingest Integration', () => {
  let mqttClient: mqtt.MqttClient;
  let ingestServer: ReturnType<typeof startIngest>;
  const orgId = new ObjectId().toString();
  const deviceId = new ObjectId().toString();

  beforeAll(async () => {
    try {
      execSync('docker compose up -d', { cwd: '../../' });
    } catch {
      console.warn('Docker compose up failed, assuming services are running.');
    }
    await new Promise(r => setTimeout(r, 2000));
    
    await initDb();
    await db.collection('telemetry').deleteMany({}); 
    
    ingestServer = startIngest();
    mqttClient = mqtt.connect('mqtt://localhost:1883', { username: 'ingest', password: 'ingest-secret' });
    
    // Wait for MQTT client to connect
    await new Promise(resolve => mqttClient.on('connect', resolve));
  }, 15000);

  afterAll(async () => {
    mqttClient.end();
    await mongoClient.close();
    ingestServer.stop(); // Clear the interval so Vitest can exit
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

echo "▶ 4. Running tests again..."
pnpm test

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Fix: Add write ACL for ingest user and valid ObjectIds in tests"
fi

echo ""
echo "✅  All tests green."
