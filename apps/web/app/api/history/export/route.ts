import { NextResponse } from 'next/server';
import { db } from '@/lib/db';
import { withAuth } from '@/lib/api-wrapper';

export const GET = withAuth(['admin', 'operator', 'viewer'], async (req, user) => {
  const { searchParams } = new URL(req.url);
  const deviceId = searchParams.get('deviceId');
  const start = searchParams.get('start');
  const end = searchParams.get('end');

  if (!deviceId || !start || !end) {
    return NextResponse.json({ error: 'Missing parameters' }, { status: 400 });
  }

  const device = await db.collection('devices').findOne({ _id: new (await import('mongodb')).ObjectId(deviceId) });
  const deviceName = device ? device.name.replace(/[^a-z0-9]/gi, '_') : 'unknown';

  // Fetch raw data
  const docs = await db.collection('telemetry')
    .find({
      'meta.deviceId': deviceId,
      'meta.orgId': user.orgId,
      timestamp: { $gte: new Date(start), $lte: new Date(end) },
    })
    .sort({ timestamp: 1 })
    .toArray();

  // Build CSV string
  const headers = ['Timestamp', 'Latitude', 'Longitude', 'Speed (km/h)', 'Heading', 'Ignition', 'Voltage (V)'].join(',');
  
  const rows = docs.map(d => {
    return [
      d.timestamp.toISOString(),
      d.lat,
      d.lng,
      d.speed,
      d.heading,
      d.ignition ? 'ON' : 'OFF',
      d.voltage
    ].join(',');
  });

  const csv = [headers, ...rows].join('\n');

  return new NextResponse(csv, {
    headers: {
      'Content-Type': 'text/csv',
      'Content-Disposition': `attachment; filename="trip_${deviceName}_${start.split('T')[0]}.csv"`,
    },
  });
});
