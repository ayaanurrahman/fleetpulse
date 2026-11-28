#!/usr/bin/env bash
###############################################################################
# FleetPulse — Phase 10 bootstrap
# Teltonika AVL Codec 8 TCP Listener & Simulator
###############################################################################

set -eu
set -o pipefail

if [ ! -d "apps/web" ]; then
  echo "✗ Error: Run this script from the root of the fleetpulse directory."
  exit 1
fi

echo "▶ 1. Building the Teltonika TCP Parser in Ingest..."
cat > apps/ingest/src/teltonika.ts <<'EOF'
import net from 'net';
import { db } from './db.js';
import { io } from './socket.js';
import { evaluateTelemetry } from './rules-engine.js';

function parseCodec8(packet: Buffer) {
  let offset = 1; // Skip Codec ID (0x08)
  const count = packet.readUInt8(offset); offset += 1;
  const records = [];

  for (let i = 0; i < count; i++) {
    const timestamp = Number(packet.readBigUInt64BE(offset)); offset += 8;
    offset += 1; // Priority (1 byte)
    const lon = packet.readInt32BE(offset) / 10000000; offset += 4;
    const lat = packet.readInt32BE(offset) / 10000000; offset += 4;
    offset += 2; // Altitude
    const angle = packet.readUInt16BE(offset); offset += 2;
    offset += 1; // Satellites
    const speed = packet.readUInt16BE(offset); offset += 2;

    // IO Element
    const eventId = packet.readUInt8(offset); offset += 1;
    const totalIO = packet.readUInt8(offset); offset += 1;
    let ignition = false;
    let voltage = 12.0;

    for (let j = 0; j < totalIO; j++) {
      const ioId = packet.readUInt8(offset); offset += 1;
      const ioVal = packet.readUInt8(offset); offset += 1; // Simplified 1-byte IO for demo
      if (ioId === 1) ignition = ioVal === 1; // DIN1
      if (ioId === 66) voltage = ioVal / 1000; // External Voltage
    }

    records.push({ timestamp, lat, lng: lon, speed, heading: angle, ignition, voltage });
  }
  return records;
}

export function startTeltonikaListener(port = 5027) {
  const server = net.createServer((socket) => {
    let buffer = Buffer.alloc(0);
    let isAuthenticated = false;
    let imei = '';

    socket.on('data', async (chunk) => {
      buffer = Buffer.concat([buffer, chunk]);

      if (!isAuthenticated) {
        if (buffer.length >= 17) {
          // IMEI packet: 2 bytes length + 15 bytes IMEI
          if (buffer[0] === 0x00 && buffer[1] === 0x0F) {
            imei = buffer.subarray(2, 17).toString('ascii');
            buffer = buffer.subarray(17);
            isAuthenticated = true;
            socket.write(Buffer.from([0x01])); // Accept
            console.log(`[tcp] Teltonika IMEI authenticated: ${imei}`);
          }
        }
        return;
      }

      while (buffer.length >= 8) {
        if (buffer.readUInt32BE(0) !== 0) {
          buffer = buffer.subarray(1);
          continue;
        }
        const dataLength = buffer.readUInt32BE(4);
        if (buffer.length >= 8 + dataLength + 4) {
          const dataField = buffer.subarray(8, 8 + dataLength);
          const codecId = dataField[0];

          if (codecId === 0x08) {
            try {
              const records = parseCodec8(dataField);
              const device = await db.collection('devices').findOne({ imeiLikeId: imei });
              
              if (device) {
                for (const record of records) {
                  const payload = { ...record, orgId: device.orgId, deviceId: device._id.toString(), timestamp: new Date(record.timestamp).toISOString() };
                  
                  if (io) io.to(`org:${device.orgId}`).emit('telemetry', payload);
                  evaluateTelemetry(device.orgId, device._id.toString(), payload).catch(console.error);
                  
                  await db.collection('telemetry').insertOne({
                    timestamp: new Date(record.timestamp),
                    meta: { orgId: device.orgId, deviceId: device._id.toString() },
                    lat: record.lat, lng: record.lng, speed: record.speed, heading: record.heading, ignition: record.ignition, voltage: record.voltage
                  });
                  await db.collection('devices').updateOne({ _id: device._id }, { $set: { lastSeenAt: new Date() } });
                }
              }

              const ack = Buffer.alloc(4);
              ack.writeUInt32BE(records.length, 0);
              socket.write(ack);
            } catch (err) {
              console.error('[tcp] Codec 8 parse error', err);
            }
          }
          buffer = buffer.subarray(8 + dataLength + 4);
        } else {
          break;
        }
      }
    });
  });
  server.listen(port, () => console.log(`[tcp] Teltonika listener running on port ${port}`));
}
EOF

echo "▶ 2. Starting the TCP Listener in Ingest Entrypoint..."
cat > apps/ingest/src/index.ts <<'EOF'
import 'dotenv/config';
import { initDb } from './db.js';
import { startIngest } from './mqtt.js';
import { startMetricsServer } from './metrics.js';
import { startSocketServer } from './socket.js';
import { startOfflineCheck } from './rules-engine.js';
import { startTeltonikaListener } from './teltonika.js';

async function main() {
  await initDb();
  startSocketServer();
  startOfflineCheck();
  startTeltonikaListener(5027);
  
  const { getMetrics } = startIngest();
  startMetricsServer(getMetrics);
}

main().catch(console.error);
EOF

echo "▶ 3. Building the Teltonika Device Simulator..."
cat > apps/simulator/src/teltonika.ts <<'EOF'
import net from 'net';
import { MongoClient } from 'mongodb';

// Standard CRC16-IBM used by Teltonika
function crc16(data: Buffer): number {
  let crc = 0x0000;
  for (let i = 0; i < data.length; i++) {
    crc ^= data[i];
    for (let j = 0; j < 8; j++) {
      if (crc & 0x0001) crc = (crc >> 1) ^ 0xA001;
      else crc >>= 1;
    }
  }
  return crc;
}

function buildCodec8Packet(imei: string, lat: number, lng: number, speed: number, heading: number) {
  // Build data field
  const timestamp = BigInt(Date.now());
  const latVal = Math.round(lat * 10000000);
  const lngVal = Math.round(lng * 10000000);

  const record = Buffer.alloc(24 + 4);
  record.writeBigUInt64BE(timestamp, 0);
  record.writeUInt8(0, 8); // Priority
  record.writeInt32BE(lngVal, 9);
  record.writeInt32BE(latVal, 13);
  record.writeUInt16BE(100, 17); // Altitude
  record.writeUInt16BE(heading, 19);
  record.writeUInt8(12, 21); // Satellites
  record.writeUInt16BE(speed, 22);
  
  // IO Element
  record.writeUInt8(0, 24); // Event ID
  record.writeUInt8(2, 25); // Total IO
  record.writeUInt8(1, 26); // IO ID 1 (Ignition)
  record.writeUInt8(1, 27); // Value ON
  record.writeUInt8(66, 28); // IO ID 66 (Voltage)
  record.writeUInt8(126, 29); // Value 12.6V

  const dataField = Buffer.concat([
    Buffer.from([0x08]), // Codec ID
    Buffer.from([0x01]), // Record Count
    record,
    Buffer.from([0x01]), // Record Count repeated
  ]);

  const preamble = Buffer.alloc(4);
  const length = Buffer.alloc(4);
  length.writeUInt32BE(dataField.length, 0);
  
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc16(dataField), 0);

  return Buffer.concat([preamble, length, dataField, crc]);
}

async function run() {
  const mongo = new MongoClient(process.env.MONGO_URL || 'mongodb://localhost:27017');
  await mongo.connect();
  const db = mongo.db('fleetpulse');
  
  // Find a device to simulate, or create one
  let device = await db.collection('devices').findOne({ name: 'Teltonika Truck' });
  if (!device) {
    const res = await db.collection('devices').insertOne({
      name: 'Teltonika Truck',
      imeiLikeId: '123456789012345', // 15 digit IMEI
      orgId: (await db.collection('orgs').findOne())?._id.toString() || 'demo',
      createdAt: new Date(),
    });
    device = await db.collection('devices').findOne({ _id: res.insertedId });
  }

  const imei = device!.imeiLikeId;
  const client = net.connect(5027, '127.0.0.1', () => {
    console.log(`[simulator] Connected to Teltonika TCP server as ${imei}`);
    // Send IMEI Packet
    const imeiPacket = Buffer.alloc(17);
    imeiPacket.writeUInt16BE(15, 0);
    imeiPacket.write(imei, 2, 15, 'ascii');
    client.write(imeiPacket);
  });

  client.on('data', (data) => {
    if (data.length === 1 && data[0] === 0x01) {
      console.log('[simulator] IMEI Authenticated. Starting GPS stream...');
      let lat = 54.6872;
      let lng = 25.2797;
      
      setInterval(() => {
        lat += (Math.random() - 0.5) * 0.001;
        lng += (Math.random() - 0.5) * 0.001;
        const packet = buildCodec8Packet(imei, lat, lng, 45, 90);
        client.write(packet);
        console.log(`[simulator] Sent Codec 8 Packet (${packet.length} bytes)`);
      }, 1000);
    }
  });

  client.on('error', console.error);
}

run().catch(console.error);
EOF

echo "▶ 4. Adding simulator script to package.json..."
node -e "
const fs = require('fs');
const pkg = JSON.parse(fs.readFileSync('apps/simulator/package.json', 'utf8'));
pkg.scripts.teltonika = 'tsx src/teltonika.ts';
fs.writeFileSync('apps/simulator/package.json', JSON.stringify(pkg, null, 2));
"

echo "▶ 5. Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Phase 10: Teltonika AVL Codec 8 TCP Listener and Simulator"
fi

echo ""
echo "✅  Phase 10 complete."
echo "To test the Teltonika TCP Listener:"
echo "1. Stop your dev server (Ctrl+C)."
echo "2. Run 'pnpm dev' to start the Ingest service."
echo "3. Open a new terminal and run: pnpm --filter @fleetpulse/simulator teltonika"
echo "4. Watch the terminal for binary Codec 8 packets being sent and parsed!"
echo "5. The 'Teltonika Truck' will appear on your live map."