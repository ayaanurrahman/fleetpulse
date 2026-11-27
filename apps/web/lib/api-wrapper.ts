import { NextRequest, NextResponse } from 'next/server';
import { cookies } from 'next/headers';
import { verifyAccessToken, TokenPayload, Role } from './auth';

export function withAuth<T = unknown>(
  allowedRoles: Role[],
  handler: (req: NextRequest, user: TokenPayload, context: T) => Promise<NextResponse>
) {
  return async (req: NextRequest, context: T) => {
    // Next.js 15: cookies() is async
    const cookieStore = await cookies();
    const token = cookieStore.get('access_token')?.value;
    
    if (!token) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 });
    }

    const user = await verifyAccessToken(token);
    if (!user) {
      return NextResponse.json({ error: 'Invalid or expired token' }, { status: 401 });
    }

    if (!allowedRoles.includes(user.role)) {
      return NextResponse.json({ error: 'Forbidden: Insufficient role' }, { status: 403 });
    }

    return handler(req, user, context);
  };
}
