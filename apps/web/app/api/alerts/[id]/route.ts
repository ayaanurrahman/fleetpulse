import { NextResponse } from 'next/server';
import { db } from '@/lib/db';
import { withAuth } from '@/lib/api-wrapper';
import { ObjectId } from 'mongodb';

export const POST = withAuth<{ params: Promise<{ id: string }> }>(['admin', 'operator'], async (req, user, context) => {
  const { id } = await context.params;
  if (!ObjectId.isValid(id)) return NextResponse.json({ error: 'Invalid ID' }, { status: 400 });

  await db.collection('alerts').updateOne(
    { _id: new ObjectId(id), orgId: user.orgId },
    { $set: { state: 'acked', ackedBy: user.sub } }
  );

  return NextResponse.json({ success: true });
});
