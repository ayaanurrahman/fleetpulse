import { NextResponse } from 'next/server';
import { db } from '@/lib/db';
import { withAuth } from '@/lib/api-wrapper';

export const GET = withAuth(['admin', 'operator', 'viewer'], async (req, user) => {
  const alerts = await db.collection('alerts').find({ orgId: user.orgId }).sort({ createdAt: -1 }).limit(50).toArray();
  return NextResponse.json(alerts.map(a => ({ ...a, _id: a._id.toString() })));
});
