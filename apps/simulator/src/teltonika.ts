import net from 'net';
import { MongoClient } from 'mongodb';

// Standard CRC16-IBM used by Teltonika
function crc16(data: Buffer): number {
  let crc = 0x0000;
  for (let i = 0; i < data.length; i++) {
    crc ^= data.readUInt8(i);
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
