#!/usr/bin/env bash
set -eu

echo "▶ Fixing withAuth wrapper to support Next.js dynamic route contexts..."
cat > apps/web/lib/api-wrapper.ts <<'EOF'
import { NextRequest, NextResponse } from 'next/server';
import { cookies } from 'next/headers';
import { verifyAccessToken, TokenPayload, Role } from './auth';

// Generic T allows passing route params (e.g., { params: { id: string } })
export function withAuth<T = unknown>(
  allowedRoles: Role[],
  handler: (req: NextRequest, user: TokenPayload, context: T) => Promise<NextResponse>
) {
  return async (req: NextRequest, context: T) => {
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

    return handler(req, user, context);
  };
}
EOF

echo "▶ Fixing DELETE device route to use generic context..."
cat > apps/web/app/api/devices/\[id\]/route.ts <<'EOF'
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
EOF

echo "▶ Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Phase 2 Fix: Support dynamic route contexts in withAuth wrapper"
fi

echo ""
echo "✅  Phase 2 successfully patched!"
echo "Run 'pnpm dev' and test the devices UI at http://localhost:3000/dashboard/devices"