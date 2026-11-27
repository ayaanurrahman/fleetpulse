#!/usr/bin/env bash
set -eu

echo "▶ 1. Updating Playwright to latest to fix peer dependencies..."
pnpm add -D -w @playwright/test@latest

echo "▶ 2. Fixing Next.js 16 async params in the DELETE route..."
cat > apps/web/app/api/devices/\[id\]/route.ts <<'EOF'
import { NextResponse } from 'next/server';
import { db } from '@/lib/db';
import { withAuth } from '@/lib/api-wrapper';
import { ObjectId } from 'mongodb';

// Next.js 16: context.params is now a Promise
export const DELETE = withAuth<{ params: Promise<{ id: string }> }>(['admin'], async (req, user, context) => {
  const { id } = await context.params; // <-- Await the params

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

echo "▶ 3. Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Fix: Next.js 16 async params and Playwright upgrade"
fi

echo ""
echo "✅  Next.js 16 compatibility fix complete!"
echo "Stop your dev server (Ctrl+C), run 'pnpm dev', and the dashboard will finally load."