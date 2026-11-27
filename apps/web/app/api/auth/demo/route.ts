import { NextResponse } from 'next/server';
import { db } from '@/lib/db';
import { signAccessToken, signRefreshToken } from '@/lib/auth';
import { cookies } from 'next/headers';

export async function POST() {
  const user = await db.collection('users').findOne({ email: 'demo@fleetpulse.com' });
  if (!user) return NextResponse.json({ error: 'Demo user not found. Run seed script.' }, { status: 500 });

  const payload = { sub: user._id.toString(), orgId: user.orgId, role: user.role };
  const accessToken = await signAccessToken(payload);
  const refreshToken = await signRefreshToken(payload);

  (await cookies()).set('access_token', accessToken, { httpOnly: true, secure: process.env.NODE_ENV === 'production', path: '/', maxAge: 15 * 60 });
  (await cookies()).set('refresh_token', refreshToken, { httpOnly: true, secure: process.env.NODE_ENV === 'production', path: '/', maxAge: 7 * 24 * 60 * 60 });

  return NextResponse.json({ success: true });
}
