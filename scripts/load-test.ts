import mqtt from 'mqtt';
import { MongoClient } from 'mongodb';

const mqttUrl = process.env.MQTT_URL || 'mqtt://localhost:1883';
const mongoUrl = process.env.MONGO_URL || 'mongodb://localhost:27017';
const NUM_DEVICES = 200;
const MSG_PER_SEC = 1;

async function run() {
  console.log(`▶ Starting Load Test: ${NUM_DEVICES} devices @ ${MSG_PER_SEC} msg/sec`);
  
  const client = mqtt.connect(mqttUrl, { username: 'ingest', password: 'ingest-secret' });
  await new Promise(resolve => client.on('connect', resolve));
  
  const mongo = new MongoClient(mongoUrl);
  await mongo.connect();
  const db = mongo.db('fleetpulse');

  // Create a test org if it doesn't exist
  let org = await db.collection('orgs').findOne({ name: 'Load Test Org' });
  if (!org) {
    const res = await db.collection('orgs').insertOne({ name: 'Load Test Org', createdAt: new Date() });
    org = { _id: res.insertedId };
  }

  const startTime = Date.now();
  let messagesSent = 0;

  const interval = setInterval(() => {
    for (let i = 0; i < NUM_DEVICES; i++) {
      const deviceId = `load-test-${i}`;
      const payload = {
        orgId: org!._id.toString(),
        deviceId,
        lat: 54.9 + (Math.random() - 0.5) * 0.1,
        lng: 23.9 + (Math.random() - 0.5) * 0.1,
        speed: 50 + (Math.random() * 20),
        heading: Math.random() * 360,
        ignition: true,
        voltage: 12.6,
        timestamp: new Date().toISOString()
      };
      client.publish(`fleet/${org!._id.toString()}/${deviceId}/telemetry`, JSON.stringify(payload));
      messagesSent++;
    }
  }, 1000 / MSG_PER_SEC);

  // Run for 15 seconds
  setTimeout(async () => {
    clearInterval(interval);
    client.end();
    
    const durationSec = (Date.now() - startTime) / 1000;
    console.log(`\n✅ Load Test Complete!`);
    console.log(`Sent ${messagesSent} messages over ${durationSec} seconds.`);
    console.log(`Rate: ${(messagesSent / durationSec).toFixed(0)} msg/sec`);
    console.log(`\nCheck the metrics endpoint to verify p95 latency:`);
    console.log(`curl localhost:9090/metrics`);
    
    await mongo.close();
    process.exit(0);
  }, 15000);
}

run().catch(console.error);
