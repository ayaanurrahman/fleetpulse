import { NextRequest, NextResponse } from 'next/server';
import { z } from 'zod';
import { db } from '@/lib/db';
import { hashPassword, signAccessToken, signRefreshToken } from '@/lib/auth';
import { cookies } from 'next/headers';
import { ObjectId } from 'mongodb';

const registerSchema = z.object({
  orgName: z.string().min(2),
  email: z.string().email(),
  password: z.string().min(6),
});

export async function POST(req: NextRequest) {
  try {
    const body = await req.json();
    const { orgName, email, password } = registerSchema.parse(body);

    const existing = await db.collection('users').findOne({ email });
    if (existing) return NextResponse.json({ error: 'Email already in use' }, { status: 400 });

    // Create Org
    const orgId = new ObjectId();
    await db.collection('orgs').insertOne({
      _id: orgId,
      name: orgName,
      createdAt: new Date(),
    });

    // Create Admin User
    const userId = new ObjectId();
    const passwordHash = await hashPassword(password);
    await db.collection('users').insertOne({
      _id: userId,
      orgId: orgId.toString(),
      email,
      passwordHash,
      role: 'admin',
      createdAt: new Date(),
    });

    const payload = { sub: userId.toString(), orgId: orgId.toString(), role: 'admin' as const };
    const accessToken = await signAccessToken(payload);
    const refreshToken = await signRefreshToken(payload);

    (await cookies()).set('access_token', accessToken, { httpOnly: true, secure: process.env.NODE_ENV === 'production', path: '/', maxAge: 15 * 60 });
    (await cookies()).set('refresh_token', refreshToken, { httpOnly: true, secure: process.env.NODE_ENV === 'production', path: '/', maxAge: 7 * 24 * 60 * 60 });

    return NextResponse.json({ success: true, orgId });
  } catch {
    return NextResponse.json({ error: 'Invalid request' }, { status: 400 });
  }
}
