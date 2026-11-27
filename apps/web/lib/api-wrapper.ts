import { NextRequest, NextResponse } from 'next/server';
import { cookies } from 'next/headers';
import { verifyAccessToken, TokenPayload, Role } from './auth';

export function withAuth(
  allowedRoles: Role[],
  handler: (req: NextRequest, user: TokenPayload) => Promise<NextResponse>
) {
  return async (req: NextRequest) => {
    const token = cookies().get('access_token')?.value;
    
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

    return handler(req, user);
  };
}
