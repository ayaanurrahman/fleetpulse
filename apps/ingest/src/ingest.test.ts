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
