import { cookies } from 'next/headers';
import { redirect } from 'next/navigation';
import { db } from '@/lib/db';
import { verifyAccessToken } from '@/lib/auth';
import { ObjectId } from 'mongodb';
import { MeFetcher } from './MeFetcher';

export default async function Dashboard() {
  const token = cookies().get('access_token')?.value;
  const payload = token ? await verifyAccessToken(token) : null;
  if (!payload) redirect('/login');

  const user = await db.collection('users').findOne({ _id: new ObjectId(payload.sub) });
  const org = await db.collection('orgs').findOne({ _id: new ObjectId(payload.orgId) });

  return (
    <div>
      <h1>Dashboard</h1>
      <p><strong>Org:</strong> {org?.name}</p>
      <p><strong>Email:</strong> {user?.email}</p>
      <p><strong>Role:</strong> {user?.role}</p>
      
      <div style={{ marginTop: 32, padding: 16, background: '#eee', borderRadius: 8 }}>
        <h3>Protected API Test</h3>
        <p>Let&apos;s verify the <code>/api/auth/me</code> route with role enforcement.</p>
        <MeFetcher />
      </div>
    </div>
  );
}
