import { NextResponse } from 'next/server';
import { z } from 'zod';
import { db } from '@/lib/db';
import { withAuth } from '@/lib/api-wrapper';

const ruleSchema = z.object({ type: z.string(), value: z.number() });

export const GET = withAuth(['admin', 'operator', 'viewer'], async (req, user) => {
  const rules = await db.collection('rules').find({ orgId: user.orgId }).toArray();
  return NextResponse.json(rules);
});

export const POST = withAuth(['admin'], async (req, user) => {
  const { type, value } = ruleSchema.parse(await req.json());
  await db.collection('rules').updateOne(
    { orgId: user.orgId, type },
    { $set: { value, updatedAt: new Date() } },
    { upsert: true }
  );
  return NextResponse.json({ success: true });
});
