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
