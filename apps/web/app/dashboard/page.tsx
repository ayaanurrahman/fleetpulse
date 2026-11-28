import { db } from '@/lib/db';
import { cookies } from 'next/headers';
import { verifyAccessToken } from '@/lib/auth';
import { getDeviceStatus } from '@/lib/device-utils';
import { OverviewCards } from '@/components/OverviewCards';
import { FleetMap } from '@/components/FleetMap';

export default async function Overview() {
  const cookieStore = await cookies();
  const token = cookieStore.get('access_token')?.value;
  
  // Safe check instead of non-null assertion
  if (!token) return null;

  const payload = await verifyAccessToken(token);
  if (!payload) return null;

  const devices = await db.collection('devices').find({ orgId: payload.orgId }).toArray();
  const onlineCount = devices.filter(d => getDeviceStatus(d.lastSeenAt) === 'online').length;
  const openAlerts = await db.collection('alerts').countDocuments({ orgId: payload.orgId, state: 'open' });

  const latestTelemetry = await db.collection('telemetry').aggregate([
    { $match: { 'meta.orgId': payload.orgId } }, { $sort: { timestamp: -1 } },
    { $group: { _id: '$meta.deviceId', lat: { $first: '$lat' }, lng: { $first: '$lng' }, speed: { $first: '$speed' }, heading: { $first: '$heading' }, ignition: { $first: '$ignition' }, voltage: { $first: '$voltage' }, timestamp: { $first: '$timestamp' } } }
  ]).toArray();

  const mapDevices = latestTelemetry.map(t => {
    const device = devices.find(d => d._id.toString() === t._id);
    return { id: t._id, name: device?.name || 'Unknown', lat: t.lat, lng: t.lng, speed: t.speed, heading: t.heading, ignition: t.ignition, voltage: t.voltage, lastSeen: t.timestamp };
  });

  return (
    <div style={{ height: 'calc(100vh - 64px)', display: 'flex', flexDirection: 'column' }}>
      <OverviewCards initialStats={{ onlineCount, totalDevices: devices.length, avgSpeed: Math.round(latestTelemetry.reduce((acc, curr) => acc + curr.speed, 0) / (latestTelemetry.length || 1)), distanceToday: '142 km', openAlerts }} />
      <div style={{ flex: 1, background: '#e4e4e7', borderRadius: 8, overflow: 'hidden' }}>
        <FleetMap initialDevices={mapDevices} />
      </div>
    </div>
  );
}
