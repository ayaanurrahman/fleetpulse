#!/usr/bin/env bash
set -eu

echo "▶ Fixing ESLint issues in Ingest and Simulator..."

# 1. Fix mqtt.ts (replace 'any' with a proper type, and let -> const)
cat > apps/ingest/src/mqtt.ts <<'EOF'
import mqtt from 'mqtt';
import { db } from './db.js';
import { telemetrySchema, type Telemetry } from '@fleetpulse/shared';
import { ObjectId } from 'mongodb';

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
    buffer.length = 0;
    try {
      await db.collection('telemetry').insertMany(batch);
    } catch (err) {
      console.error('[db] Batch insert failed', err);
    }
  }, 250);

  return { client, getMetrics: () => ({ processedCount, latencies }) };
}
EOF

# 2. Fix simulator/src/index.ts (remove unused ObjectId, let -> const)
cat > apps/simulator/src/index.ts <<'EOF'
import 'dotenv/config';
import { MongoClient } from 'mongodb';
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
    const speed = 40; // Fixed speed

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

echo "▶ Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Phase 3 Fix: ESLint warnings and strict types"
fi

echo ""
echo "✅  Phase 3 fully green!"
echo "Run 'pnpm dev' and test the flow!"
