import { db } from '@/lib/db';
import { cookies } from 'next/headers';
import { verifyAccessToken } from '@/lib/auth';
import { AlertsList } from './AlertsList';
import { AlertPayload } from '@fleetpulse/shared';

export default async function AlertsPage() {
  const token = (await cookies()).get('access_token')?.value;
  const payload = await verifyAccessToken(token!);
  if (!payload) return null;

  const alerts = await db.collection('alerts').find({ orgId: payload.orgId }).sort({ createdAt: -1 }).limit(50).toArray();
  const mapped = alerts.map(a => ({ ...a, _id: a._id.toString() })) as AlertPayload[];

  return (
    <div>
      <h1 style={{ marginTop: 0 }}>Alerts</h1>
      <AlertsList initialAlerts={mapped} />
    </div>
  );
}
