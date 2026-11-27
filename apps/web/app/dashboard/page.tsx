import { db } from '@/lib/db';
import { ObjectId } from 'mongodb';
import { cookies } from 'next/headers';
import { verifyAccessToken } from '@/lib/auth';

export default async function Overview() {
  const token = cookies().get('access_token')?.value;
  const payload = await verifyAccessToken(token!);
  
  const org = await db.collection('orgs').findOne({ _id: new ObjectId(payload!.orgId) });

  return (
    <div>
      <h1 style={{ marginTop: 0 }}>Overview</h1>
      <p style={{ color: '#555' }}>Welcome to {org?.name}.</p>
      <div style={{ marginTop: 32, display: 'flex', gap: 16 }}>
        <div style={{ padding: 24, background: '#fff', borderRadius: 8, flex: 1 }}>
          <h3 style={{ margin: 0, color: '#888', fontSize: 14, textTransform: 'uppercase' }}>Next step</h3>
          <p style={{ margin: '8px 0 0 0', fontSize: 18 }}>Add your first device</p>
        </div>
      </div>
    </div>
  );
}
