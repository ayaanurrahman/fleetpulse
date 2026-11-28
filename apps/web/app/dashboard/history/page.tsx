import { db } from '@/lib/db';
import { cookies } from 'next/headers';
import { verifyAccessToken } from '@/lib/auth';
import { HistoryPlayer } from './HistoryPlayer';

export default async function HistoryPage() {
  const cookieStore = await cookies();
  const token = cookieStore.get('access_token')?.value;
  if (!token) return null;

  const payload = await verifyAccessToken(token);
  if (!payload) return null;

  const devices = await db.collection('devices').find({ orgId: payload.orgId }).toArray();
  const mappedDevices = devices.map(d => ({ id: d._id.toString(), name: d.name }));

  return (
    <div style={{ height: 'calc(100vh - 64px)', display: 'flex', flexDirection: 'column' }}>
      <h1 style={{ marginTop: 0 }}>Trip Playback</h1>
      <HistoryPlayer devices={mappedDevices} />
    </div>
  );
}
