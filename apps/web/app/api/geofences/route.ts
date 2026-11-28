import { NextResponse } from 'next/server';
import { z } from 'zod';
import { db } from '@/lib/db';
import { withAuth } from '@/lib/api-wrapper';

const geoSchema = z.object({ name: z.string(), geometry: z.record(z.string(), z.unknown()) });

export const GET = withAuth(['admin', 'operator', 'viewer'], async (req, user) => {
  const geofences = await db.collection('geofences').find({ orgId: user.orgId }).toArray();
  return NextResponse.json(geofences.map(g => ({ ...g, _id: g._id.toString() })));
});

export const POST = withAuth(['admin'], async (req, user) => {
  const { name, geometry } = geoSchema.parse(await req.json());
  await db.collection('geofences').insertOne({ orgId: user.orgId, name, geometry, createdAt: new Date() });
  return NextResponse.json({ success: true });
});
