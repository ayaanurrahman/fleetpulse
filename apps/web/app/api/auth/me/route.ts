import { NextResponse } from 'next/server';
import { withAuth } from '@/lib/api-wrapper';
import { db } from '@/lib/db';
import { ObjectId } from 'mongodb';

export const GET = withAuth(['admin', 'operator', 'viewer'], async (req, user) => {
  const dbUser = await db.collection('users').findOne({ _id: new ObjectId(user.sub) });
  const org = await db.collection('orgs').findOne({ _id: new ObjectId(user.orgId) });
  
  return NextResponse.json({
    user: { email: dbUser?.email, role: dbUser?.role },
    org: { name: org?.name },
  });
});
