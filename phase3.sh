#!/usr/bin/env bash
###############################################################################
# FleetPulse — Phase 3 bootstrap
# MQTT Ingest Pipeline, Zod validation, Mongo Time-Series, Simulator (F7)
###############################################################################

set -eu
set -o pipefail

if [ ! -d "apps/web" ]; then
  echo "✗ Error: Run this script from the root of the fleetpulse directory."
  exit 1
fi

echo "▶ 1. Ensuring Docker is up and setting up master 'ingest' MQTT user..."
docker compose up -d
sleep 2

# Add master ingest user to Mosquitto
docker exec fleetpulse-mosquitto mosquitto_passwd -b /mosquitto/config/passwd ingest ingest-secret
# Allow ingest to read all telemetry topics
if ! grep -q "user ingest" docker/mosquitto/config/acl; then
  echo -e "\nuser ingest\ntopic read fleet/#" >> docker/mosquitto/config/acl
fi
# Reload Mosquitto
docker exec fleetpulse-mosquitto kill -HUP 1 || docker restart fleetpulse-mosquitto
sleep 2

echo "▶ 2. Adding dotenv to backend apps..."
pnpm --filter @fleetpulse/ingest add dotenv
pnpm --filter @fleetpulse/simulator add dotenv mongodb

echo "▶ 3. Updating Shared Telemetry Schema..."
cat > packages/shared/src/index.ts <<'EOF'
import { z } from 'zod';

export const telemetrySchema = z.object({
  orgId: z.string(),
  deviceId: z.string(),
  lat: z.number().min(-90).max(90),
  lng: z.number().min(-180).max(180),
  speed: z.number().nonnegative(),
  heading: z.number().min(0).max(360),
  ignition: z.boolean(),
  voltage: z.number().nonnegative(),
  timestamp: z.string().datetime(),
});

export type Telemetry = z.infer<typeof telemetrySchema>;
EOF

echo "▶ 4. Building Ingest Service..."
mkdir -p apps/ingest/src

# Ingest: DB Setup (Time-Series)
cat > apps/ingest/src/db.ts <<'EOF'
import { MongoClient } from 'mongodb';

const uri = process.env.MONGO_URL || 'mongodb://localhost:27017';
const dbName = process.env.MONGO_DB || 'fleetpulse';

export const client = new MongoClient(uri);
export const db = client.db(dbName);

export async function initDb() {
  await client.connect();
  const collections = await db.listCollections({ name: 'telemetry' }).toArray();
  if (collections.length === 0) {
    await db.createCollection('telemetry', {
      timeseries: {
        timeField: 'timestamp',
        metaField: 'meta',
        granularity: 'seconds',
      },
    });
    console.log('[db] Created time-series telemetry collection');
  }
}
EOF

# Ingest: MQTT Handler & Batcher
cat > apps/ingest/src/mqtt.ts <<'EOF'
import mqtt from 'mqtt';
import { db } from './db.js';
import { telemetrySchema } from '@fleetpulse/shared';
import { ObjectId } from 'mongodb';

const mqttUrl = process.env.MQTT_URL || 'mqtt://localhost:1883';
const INGEST_USER = 'ingest';
const INGEST_PASS = 'ingest-secret';

let buffer: any[] = [];
let processedCount = 0;
let latencies: number[] = [];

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

      const doc = {
        timestamp: new Date(parsed.timestamp),
        meta: { orgId: parsed.orgId, deviceId: parsed.deviceId },
        lat: parsed.lat,
        lng: parsed.lng,
        speed: parsed.speed,
        heading: parsed.heading,
        ignition: parsed.ignition,
        voltage: parsed.voltage,
      };

      buffer.push(doc);
      processedCount++;
      
      const latency = performance.now() - start;
      latencies.push(latency);
      if (latencies.length > 1000) latencies.shift(); // keep last 1000

      // Update lastSeen (fire and forget)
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

  // Flush buffer every 250ms
  setInterval(async () => {
    if (buffer.length === 0) return;
    const batch = [...buffer];
    buffer = [];
    try {
      await db.collection('telemetry').insertMany(batch);
    } catch (err) {
      console.error('[db] Batch insert failed', err);
    }
  }, 250);

  return { client, getMetrics: () => ({ processedCount, latencies }) };
}
EOF

# Ingest: Metrics Server
cat > apps/ingest/src/metrics.ts <<'EOF'
import http from 'http';

export function startMetricsServer(getStats: () => { processedCount: number, latencies: number[] }) {
  const server = http.createServer((req, res) => {
    if (req.url === '/metrics') {
      const stats = getStats();
      const sorted = [...stats.latencies].sort((a, b) => a - b);
      const p95 = sorted[Math.floor(sorted.length * 0.95)] || 0;

      res.writeHead(200, { 'Content-Type': 'text/plain' });
      res.end(`# HELP fleetpulse_ingest_messages_total Total messages processed
# TYPE fleetpulse_ingest_messages_total counter
fleetpulse_ingest_messages_total ${stats.processedCount}
# HELP fleetpulse_ingest_latency_p95_ms P95 handling latency in ms
# TYPE fleetpulse_ingest_latency_p95_ms gauge
fleetpulse_ingest_latency_p95_ms ${p95.toFixed(2)}
`);
    } else {
      res.writeHead(404).end();
    }
  });

  server.listen(9090, () => {
    console.log('[metrics] Server running on http://localhost:9090/metrics');
  });
}
EOF

# Ingest: Entrypoint
cat > apps/ingest/src/index.ts <<'EOF'
import 'dotenv/config';
import { initDb } from './db.js';
import { startIngest } from './mqtt.js';
import { startMetricsServer } from './metrics.js';

async function main() {
  await initDb();
  const { getMetrics } = startIngest();
  startMetricsServer(getMetrics);
}

main().catch(console.error);
EOF

# Ingest: Integration Test
cat > apps/ingest/src/ingest.test.ts <<'EOF'
import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import mqtt from 'mqtt';
import { MongoClient } from 'mongodb';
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

    await new Promise<void>((resolve) => {
      mqttClient.publish('fleet/org1/device1/telemetry', JSON.stringify(payload), resolve);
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

echo "▶ 5. Building Simulator (F7)..."
mkdir -p apps/simulator/src

cat > apps/simulator/src/index.ts <<'EOF'
import 'dotenv/config';
import { MongoClient, ObjectId } from 'mongodb';
import mqtt from 'mqtt';

const mongoUri = process.env.MONGO_URL || 'mongodb://localhost:27017';
const mqttUrl = process.env.MQTT_URL || 'mqtt://localhost:1883';

async function run() {
  const mongo = new MongoClient(mongoUri);
  await mongo.connect();
  const db = mongo.db('fleetpulse');

  const devices = await db.collection('devices').find().toArray();
  if (devices.length === 0) {
    console.log('[simulator] No devices found in DB. Create one in the UI first!');
    process.exit(1);
  }

  console.log(`[simulator] Starting ${devices.length} devices around Kaunas...`);

  for (const device of devices) {
    const client = mqtt.connect(mqttUrl, {
      username: device.mqttUsername,
      password: device.mqttPassword,
    });

    let lat = 54.6872 + (Math.random() - 0.5) * 0.05;
    let lng = 25.2797 + (Math.random() - 0.5) * 0.05;
    let heading = Math.random() * 360;
    let speed = 40;

    client.on('connect', () => {
      console.log(`[simulator] Connected: ${device.name} (${device.mqttUsername})`);
      
      setInterval(() => {
        // Move a bit
        heading = (heading + (Math.random() - 0.5) * 20) % 360;
        const rad = (heading * Math.PI) / 180;
        const speedKph = speed + (Math.random() - 0.5) * 5;
        
        lat += Math.cos(rad) * (speedKph / 3600 / 111);
        lng += Math.sin(rad) * (speedKph / 3600 / 75);

        // Occasional fault injection
        const hasFault = Math.random() < 0.01;
        const isIgnitionOn = !hasFault;
        
        const payload = {
          orgId: device.orgId,
          deviceId: device._id.toString(),
          lat, lng,
          speed: isIgnitionOn ? speedKph : 0,
          heading,
          ignition: isIgnitionOn,
          voltage: 12.6 - (hasFault ? 2.0 : 0),
          timestamp: new Date().toISOString(),
        };

        const topic = `fleet/${device.orgId}/${device._id.toString()}/telemetry`;
        client.publish(topic, JSON.stringify(payload));
      }, 1000); // 1 msg/sec
    });
  }
}

run().catch(console.error);
EOF

echo "▶ 6. Validating types and linting..."
pnpm typecheck
pnpm lint
pnpm format

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Phase 3: MQTT Ingest Pipeline, Time-Series DB, Simulator"
fi

echo ""
echo "✅  Phase 3 complete."
echo "To test the data flow:"
echo "  1. pnpm dev"
echo "  2. Go to http://localhost:3000/dashboard/devices to create a device."
echo "  3. The simulator will automatically pick it up, connect with its credentials, and start sending data!"
echo "  4. Check the metrics at http://localhost:9090/metrics"
echo ""