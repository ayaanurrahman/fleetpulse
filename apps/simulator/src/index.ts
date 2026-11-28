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
    let lng = 23.9 + (Math.random() - 0.5) * 0.05;
    let heading = Math.random() * 360;
    const speed = 40; // Fixed speed

    client.on('connect', () => {
      console.log(`[simulator] Connected: ${device.name} (${device.mqttUsername})`);
      
      setInterval(() => {
        // Move a bit
        heading = (heading + (Math.random() - 0.5) * 20 + 360) % 360;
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
