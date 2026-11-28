#!/usr/bin/env bash
set -eu

echo "▶ 1. Fixing the Shared telemetry schema test..."
cat > packages/shared/src/index.test.ts <<'EOF'
import { describe, it, expect } from 'vitest';
import { telemetrySchema } from './index.js';

describe('telemetrySchema', () => {
  it('accepts a valid payload', () => {
    const payload = {
      orgId: 'org1',
      deviceId: 'device1',
      lat: 54.9,
      lng: 23.9,
      speed: 12,
      heading: 90,
      ignition: true,
      voltage: 12.6,
      timestamp: new Date().toISOString(),
    };
    expect(telemetrySchema.safeParse(payload).success).toBe(true);
  });

  it('rejects out-of-range latitude', () => {
    const payload = {
      orgId: 'org1',
      deviceId: 'device1',
      lat: 999,
      lng: 23.9,
      speed: 12,
      heading: 90,
      ignition: true,
      voltage: 12.6,
      timestamp: new Date().toISOString(),
    };
    expect(telemetrySchema.safeParse(payload).success).toBe(false);
  });
});
EOF

echo "▶ 2. Fixing the Ingest interval hanging the test runner..."
cat > apps/ingest/src/mqtt.ts <<'EOF'
import mqtt from 'mqtt';
import { db } from './db.js';
import { telemetrySchema, type Telemetry } from '@fleetpulse/shared';
import { ObjectId } from 'mongodb';
import { io } from './socket.js';
import { evaluateTelemetry } from './rules-engine.js';

const mqttUrl = process.env.MQTT_URL || 'mqtt://localhost:1883';
const INGEST_USER = 'ingest';
const INGEST_PASS = 'ingest-secret';

type TelemetryDoc = Omit<Telemetry, 'orgId' | 'deviceId' | 'timestamp'> & {
  timestamp: Date;
  meta: { orgId: string; deviceId: string };
};

const buffer: TelemetryDoc[] = [];
let processedCount = 0;
const latencies: number[] = [];

export function startIngest() {
  const client = mqtt.connect(mqttUrl, {
    username: INGEST_USER,
    password: INGEST_PASS,
  });

  client.on('connect', () => {
    console.log('[mqtt] Connected to broker');
    client.subscribe('fleet/+/+/telemetry', (err) => {
      if (!err) console.log('[mqtt] Subscribed to fleet/+/+/telemetry');
    });
  });

  client.on('message', (topic, payload) => {
    const start = performance.now();
    try {
      const raw = JSON.parse(payload.toString());
      const parsed = telemetrySchema.parse(raw);

      const doc: TelemetryDoc = {
        timestamp: new Date(parsed.timestamp),
        meta: { orgId: parsed.orgId, deviceId: parsed.deviceId },
        lat: parsed.lat,
        lng: parsed.lng,
        speed: parsed.speed,
        heading: parsed.heading,
        ignition: parsed.ignition,
        voltage: parsed.voltage,
      };

      if (io) {
        io.to(`org:${parsed.orgId}`).emit('telemetry', doc);
      }

      evaluateTelemetry(parsed.orgId, parsed.deviceId, parsed).catch(console.error);

      buffer.push(doc);
      processedCount++;
      
      const latency = performance.now() - start;
      latencies.push(latency);
      if (latencies.length > 1000) latencies.shift();

      if (ObjectId.isValid(parsed.deviceId)) {
        db.collection('devices').updateOne(
          { _id: new ObjectId(parsed.deviceId) },
          { $set: { lastSeenAt: new Date() } }
        ).catch(console.error);
      }
    } catch (err) {
      console.error('[mqtt] Invalid message dropped:', err);
    }
  });

  const flushInterval = setInterval(async () => {
    if (buffer.length === 0) return;
    const batch = [...buffer];
    buffer.length = 0;
    try {
      await db.collection('telemetry').insertMany(batch);
    } catch (err) {
      console.error('[db] Batch insert failed', err);
    }
  }, 250);

  return { 
    client, 
    getMetrics: () => ({ processedCount, latencies }),
    stop: () => {
      clearInterval(flushInterval);
      client.end();
    }
  };
}
EOF

echo "▶ 3. Updating the integration test to call stop()..."
cat > apps/ingest/src/ingest.test.ts <<'EOF'
import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import mqtt from 'mqtt';
import { startIngest } from './mqtt.js';
import { initDb, client as mongoClient, db } from './db.js';
import { execSync } from 'child_process';

describe('MQTT Ingest Integration', () => {
  let mqttClient: mqtt.MqttClient;
  let ingestServer: ReturnType<typeof startIngest>;

  beforeAll(async () => {
    try {
      execSync('docker compose up -d', { cwd: '../../' });
    } catch (e) {
      console.warn('Docker compose up failed, assuming services are running.');
    }
    await new Promise(r => setTimeout(r, 2000));
    
    await initDb();
    await db.collection('telemetry').deleteMany({}); 
    
    ingestServer = startIngest();
    mqttClient = mqtt.connect('mqtt://localhost:1883', { username: 'ingest', password: 'ingest-secret' });
  }, 15000);

  afterAll(async () => {
    mqttClient.end();
    await mongoClient.close();
    ingestServer.stop(); // Clear the interval so Vitest can exit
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

    await new Promise(r => setTimeout(r, 500));

    const count = await db.collection('telemetry').countDocuments();
    expect(count).toBeGreaterThan(0);
    
    const doc = await db.collection('telemetry').findOne({ 'meta.deviceId': 'device1' });
    expect(doc).toBeTruthy();
    expect(doc?.speed).toBe(10);
  });
});
EOF

echo "▶ 4. Running tests..."
pnpm test

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Fix: Update schema test payload and clear MQTT interval in tests"
fi

echo ""
echo "✅  All tests green."
echo "Push to GitHub to verify CI passes."