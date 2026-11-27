import { NextResponse } from 'next/server';
import { db } from '@/lib/db';
import { withAuth } from '@/lib/api-wrapper';
import { ObjectId } from 'mongodb';

export const DELETE = withAuth<{ params: { id: string } }>(['admin'], async (req, user, context) => {
  const { id } = context.params;
  
  if (!id || !ObjectId.isValid(id)) {
    return NextResponse.json({ error: 'Invalid ID' }, { status: 400 });
  }

  const result = await db.collection('devices').deleteOne({
    _id: new ObjectId(id),
    orgId: user.orgId,
  });

  if (result.deletedCount === 0) {
    return NextResponse.json({ error: 'Device not found' }, { status: 404 });
  }

  return NextResponse.json({ success: true });
});
