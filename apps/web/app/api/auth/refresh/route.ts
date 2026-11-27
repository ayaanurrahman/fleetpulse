import { NextResponse } from 'next/server';
import { cookies } from 'next/headers';
import { verifyRefreshToken, signAccessToken, signRefreshToken } from '@/lib/auth';

export async function POST() {
  const refreshToken = (await cookies()).get('refresh_token')?.value;
  if (!refreshToken) return NextResponse.json({ error: 'No refresh token' }, { status: 401 });

  const payload = await verifyRefreshToken(refreshToken);
  if (!payload) return NextResponse.json({ error: 'Invalid refresh token' }, { status: 401 });

  // Rotate tokens
  const newPayload = { sub: payload.sub, orgId: payload.orgId, role: payload.role };
  const newAccess = await signAccessToken(newPayload);
  const newRefresh = await signRefreshToken(newPayload);

  (await cookies()).set('access_token', newAccess, { httpOnly: true, secure: process.env.NODE_ENV === 'production', path: '/', maxAge: 15 * 60 });
  (await cookies()).set('refresh_token', newRefresh, { httpOnly: true, secure: process.env.NODE_ENV === 'production', path: '/', maxAge: 7 * 24 * 60 * 60 });

  return NextResponse.json({ success: true });
}
