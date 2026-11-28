#!/usr/bin/env bash
set -eu

echo "▶ 1. Fixing Teltonika payload shape for the UI..."
cat > apps/ingest/src/teltonika.ts <<'EOF'
import net from 'net';
import { db } from './db.js';
import { io } from './socket.js';
import { evaluateTelemetry } from './rules-engine.js';

function parseCodec8(packet: Buffer) {
  let offset = 1;
  const count = packet.readUInt8(offset); offset += 1;
  const records = [];

  for (let i = 0; i < count; i++) {
    const timestamp = Number(packet.readBigUInt64BE(offset)); offset += 8;
    offset += 1; // Priority
    const lon = packet.readInt32BE(offset) / 10000000; offset += 4;
    const lat = packet.readInt32BE(offset) / 10000000; offset += 4;
    offset += 2; // Altitude
    const angle = packet.readUInt16BE(offset); offset += 2;
    offset += 1; // Satellites
    const speed = packet.readUInt16BE(offset); offset += 2;

    const eventId = packet.readUInt8(offset); offset += 1;
    const totalIO = packet.readUInt8(offset); offset += 1;
    let ignition = false;
    let voltage = 12.0;

    for (let j = 0; j < totalIO; j++) {
      const ioId = packet.readUInt8(offset); offset += 1;
      const ioVal = packet.readUInt8(offset); offset += 1;
      if (ioId === 1) ignition = ioVal === 1;
      if (ioId === 66) voltage = ioVal / 1000;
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
        if (buffer.length >= 17 && buffer[0] === 0x00 && buffer[1] === 0x0F) {
          imei = buffer.subarray(2, 17).toString('ascii');
          buffer = buffer.subarray(17);
          isAuthenticated = true;
          socket.write(Buffer.from([0x01]));
          console.log(`[tcp] Teltonika IMEI authenticated: ${imei}`);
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
          const codecId = dataField.readUInt8(0);

          if (codecId === 0x08) {
            try {
              const records = parseCodec8(dataField);
              const device = await db.collection('devices').findOne({ imeiLikeId: imei });
              
              if (device) {
                for (const record of records) {
                  // Flat payload for the rules engine
                  const rulePayload = { ...record, orgId: device.orgId, deviceId: device._id.toString(), timestamp: new Date(record.timestamp).toISOString() };
                  
                  // Nested payload for the UI (matches MQTT format)
                  const socketPayload = {
                    meta: { orgId: device.orgId, deviceId: device._id.toString() },
                    timestamp: rulePayload.timestamp,
                    lat: record.lat,
                    lng: record.lng,
                    speed: record.speed,
                    heading: record.heading,
                    ignition: record.ignition,
                    voltage: record.voltage
                  };
                  
                  if (io) io.to(`org:${device.orgId}`).emit('telemetry', socketPayload);
                  evaluateTelemetry(device.orgId, device._id.toString(), rulePayload).catch(console.error);
                  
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

echo "▶ 2. Adding defensive checks to the UI components..."
# Add a quick guard in FleetMap
sed -i '' "s/      setDevices(prev => ({ ...prev, \[data.meta.deviceId\]:/      if (!data || !data.meta || !data.meta.deviceId) return;\n      setDevices(prev => ({ ...prev, [data.meta.deviceId]:/" apps/web/components/FleetMap.tsx

# Add a quick guard in DeviceList
sed -i '' "s/      setDevices(prev => prev.map(d => {/      if (!data || !data.meta || !data.meta.deviceId) return;\n      setDevices(prev => prev.map(d => {/" apps/web/app/dashboard/devices/DeviceList.tsx

echo "▶ Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Fix: Standardize Teltonika Socket.io payload and add UI guards"
fi

echo ""
echo "✅  Fix applied."
echo "1. Restart 'pnpm dev'."
echo "2. Run 'pnpm --filter @fleetpulse/simulator teltonika' in a new terminal."