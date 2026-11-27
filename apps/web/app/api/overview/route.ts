import { NextResponse } from 'next/server';
import { db } from '@/lib/db';
import { withAuth } from '@/lib/api-wrapper';
import { getDeviceStatus } from '@/lib/device-utils';

export const GET = withAuth(['admin', 'operator', 'viewer'], async (req, user) => {
  const devices = await db.collection('devices').find({ orgId: user.orgId }).toArray();
  
  const onlineCount = devices.filter(d => getDeviceStatus(d.lastSeenAt) === 'online').length;
  
  // Get latest telemetry for avg speed
  // In a real app, you'd cache this, but for Phase 5, we'll do a quick query
  const latestTelemetry = await db.collection('telemetry')
    .aggregate([
      { $match: { 'meta.orgId': user.orgId } },
      { $sort: { timestamp: -1 } },
      { $group: { _id: '$meta.deviceId', speed: { $first: '$speed' } } }
    ]).toArray();

  const avgSpeed = latestTelemetry.length > 0 
    ? latestTelemetry.reduce((acc, curr) => acc + curr.speed, 0) / latestTelemetry.length 
    : 0;

  return NextResponse.json({
    onlineCount,
    totalDevices: devices.length,
    avgSpeed: Math.round(avgSpeed),
    distanceToday: '142 km', // Mocked for Phase 5, will be real in Phase 7
    openAlerts: 0,           // Will be real in Phase 6
  });
});
