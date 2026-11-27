import { NextRequest, NextResponse } from 'next/server';
import { z } from 'zod';
import { db } from '@/lib/db';
import { verifyPassword, signAccessToken, signRefreshToken } from '@/lib/auth';
import { cookies } from 'next/headers';

const loginSchema = z.object({
  email: z.string().email(),
  password: z.string(),
});

export async function POST(req: NextRequest) {
  try {
    const body = await req.json();
    const { email, password } = loginSchema.parse(body);

    const user = await db.collection('users').findOne({ email });
    if (!user) return NextResponse.json({ error: 'Invalid credentials' }, { status: 401 });

    const valid = await verifyPassword(password, user.passwordHash);
    if (!valid) return NextResponse.json({ error: 'Invalid credentials' }, { status: 401 });

    const payload = { sub: user._id.toString(), orgId: user.orgId, role: user.role };
    const accessToken = await signAccessToken(payload);
    const refreshToken = await signRefreshToken(payload);

    (await cookies()).set('access_token', accessToken, { httpOnly: true, secure: process.env.NODE_ENV === 'production', path: '/', maxAge: 15 * 60 });
    (await cookies()).set('refresh_token', refreshToken, { httpOnly: true, secure: process.env.NODE_ENV === 'production', path: '/', maxAge: 7 * 24 * 60 * 60 });

    return NextResponse.json({ success: true, role: user.role });
  } catch {
    return NextResponse.json({ error: 'Invalid request' }, { status: 400 });
  }
}
