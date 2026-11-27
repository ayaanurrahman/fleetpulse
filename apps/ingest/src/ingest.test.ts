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
