#!/usr/bin/env bash
set -eu

echo "▶ 1. Creating the internal demo simulator..."
cat > apps/ingest/src/demo.ts <<'EOF'
import { db } from './db.js';
import mqtt from 'mqtt';
import { ObjectId } from 'mongodb';

export async function startDemoSimulator() {
  console.log('[demo] Starting internal demo simulator...');
  
  // 1. Ensure we have a demo org and devices
  let org = await db.collection('orgs').findOne({ name: 'Demo Fleet' });
  if (!org) {
    const res = await db.collection('orgs').insertOne({ name: 'Demo Fleet', createdAt: new Date() });
    org = { _id: res.insertedId };
  }

  // Ensure we have at least 20 devices
  const count = await db.collection('devices').countDocuments({ orgId: org._id.toString() });
  if (count < 20) {
    console.log('[demo] Seeding demo devices...');
    const newDevices = [];
    for (let i = 0; i < 20; i++) {
      newDevices.push({
        _id: new ObjectId(),
        orgId: org._id.toString(),
        name: `Demo Truck ${i + 1}`,
        imeiLikeId: `demo-${i + 1}`,
        lastSeenAt: null,
        createdAt: new Date(),
      });
    }
    await db.collection('devices').insertMany(newDevices);
  }

  const devices = await db.collection('devices').find({ orgId: org._id.toString() }).toArray();
  
  // 2. Connect to MQTT and simulate
  const mqttUrl = process.env.MQTT_URL || 'mqtt://broker.emqx.io:1883';
  const client = mqtt.connect(mqttUrl);
  
  client.on('connect', () => {
    console.log(`[demo] Simulator connected to ${mqttUrl}. Driving ${devices.length} trucks.`);
    
    const states = new Map();

    setInterval(() => {
      for (const device of devices) {
        if (!states.has(device._id.toString())) {
          states.set(device._id.toString(), {
            lat: 54.6872 + (Math.random() - 0.5) * 0.05,
            lng: 25.2797 + (Math.random() - 0.5) * 0.05,
            heading: Math.random() * 360,
          });
        }

        const state = states.get(device._id.toString());
        
        // Update heading and position
        state.heading = (state.heading + (Math.random() - 0.5) * 20 + 360) % 360;
        const rad = (state.heading * Math.PI) / 180;
        const speed = 40 + (Math.random() - 0.5) * 10;
        
        state.lat += Math.cos(rad) * (speed / 3600 / 111);
        state.lng += Math.sin(rad) * (speed / 3600 / 75);

        const payload = {
          orgId: device.orgId,
          deviceId: device._id.toString(),
          lat: state.lat,
          lng: state.lng,
          speed,
          heading: state.heading,
          ignition: true,
          voltage: 12.6,
          timestamp: new Date().toISOString(),
        };

        client.publish(`fleet/${device.orgId}/${device._id.toString()}/telemetry`, JSON.stringify(payload));
      }
    }, 1000);
  });
}
EOF

echo "▶ 2. Hooking it into the Ingest entrypoint..."
cat > apps/ingest/src/index.ts <<'EOF'
import 'dotenv/config';
import { initDb } from './db.js';
import { startIngest } from './mqtt.js';
import { startMetricsServer } from './metrics.js';
import { startSocketServer } from './socket.js';
import { startOfflineCheck } from './rules-engine.js';
import { startTeltonikaListener } from './teltonika.js';
import { startDemoSimulator } from './demo.js';

async function main() {
  await initDb();
  startSocketServer();
  startOfflineCheck();
  startTeltonikaListener(5027);
  
  const { getMetrics } = startIngest();
  startMetricsServer(getMetrics);

  // If DEMO_MODE is true, start the internal simulator
  if (process.env.DEMO_MODE === 'true') {
    await startDemoSimulator();
  }
}

main().catch(console.error);
EOF

echo "▶ 3. Updating lockfile..."
pnpm install

echo "▶ 4. Testing build..."
pnpm --filter @fleetpulse/ingest build

echo "✅  Done! Push to GitHub:"
echo "git add ."
echo "git commit -m 'Feat: Add internal demo simulator for Render free tier'"
echo "git push origin main"