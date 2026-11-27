import { db } from '@/lib/db';
import { getDeviceStatus } from '@/lib/device-utils';
import { DeviceList } from './DeviceList';

export default async function DevicesPage() {
  const devices = await db.collection('devices').find().toArray();
  const mapped = devices.map(d => ({
    id: d._id.toString(),
    name: d.name,
    imeiLikeId: d.imeiLikeId,
    status: getDeviceStatus(d.lastSeenAt),
    lastSeenAt: d.lastSeenAt,
  }));

  return (
    <div>
      <h1 style={{ marginTop: 0 }}>Devices</h1>
      <DeviceList initialDevices={mapped} />
    </div>
  );
}
