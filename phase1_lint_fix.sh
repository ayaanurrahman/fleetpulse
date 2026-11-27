#!/usr/bin/env bash
set -eu

echo "▶ Fixing ESLint errors in Dashboard..."
# 1. Extract the client component to its own file to fix the 'use client' error
cat > apps/web/app/dashboard/MeFetcher.tsx <<'EOF'
'use client';
import { useEffect, useState } from 'react';

export function MeFetcher() {
  const [data, setData] = useState<Record<string, unknown> | null>(null);
  
  useEffect(() => {
    fetch('/api/auth/me')
      .then(r => r.json())
      .then((d) => setData(d));
  }, []);

  return <pre style={{ fontSize: 12 }}>{data ? JSON.stringify(data, null, 2) : 'Loading...'}</pre>;
}
EOF

# 2. Clean up the main dashboard page (pure server component now)
cat > apps/web/app/dashboard/page.tsx <<'EOF'
import { cookies } from 'next/headers';
import { redirect } from 'next/navigation';
import { db } from '@/lib/db';
import { verifyAccessToken } from '@/lib/auth';
import { ObjectId } from 'mongodb';
import { MeFetcher } from './MeFetcher';

export default async function Dashboard() {
  const token = cookies().get('access_token')?.value;
  const payload = token ? await verifyAccessToken(token) : null;
  if (!payload) redirect('/login');

  const user = await db.collection('users').findOne({ _id: new ObjectId(payload.sub) });
  const org = await db.collection('orgs').findOne({ _id: new ObjectId(payload.orgId) });

  return (
    <div>
      <h1>Dashboard</h1>
      <p><strong>Org:</strong> {org?.name}</p>
      <p><strong>Email:</strong> {user?.email}</p>
      <p><strong>Role:</strong> {user?.role}</p>
      
      <div style={{ marginTop: 32, padding: 16, background: '#eee', borderRadius: 8 }}>
        <h3>Protected API Test</h3>
        <p>Let&apos;s verify the <code>/api/auth/me</code> route with role enforcement.</p>
        <MeFetcher />
      </div>
    </div>
  );
}
EOF

echo "▶ Fixing unused variables in API routes and seed..."
# 3. Login route: remove unused 'error' variable
sed -i '' 's/} catch (error) {/} catch {/' apps/web/app/api/auth/login/route.ts

# 4. Register route: remove unused 'error' variable
sed -i '' 's/} catch (error) {/} catch {/' apps/web/app/api/auth/register/route.ts

# 5. Refresh route: remove unused 'req' parameter
sed -i '' 's/import { NextRequest, NextResponse } from/import { NextResponse } from/' apps/web/app/api/auth/refresh/route.ts
sed -i '' 's/export async function POST(req: NextRequest) {/export async function POST() {/' apps/web/app/api/auth/refresh/route.ts

# 6. Seed script: remove unused ObjectId import
sed -i '' 's/import { MongoClient, ObjectId } from/import { MongoClient } from/' apps/web/scripts/seed.ts

echo "▶ Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Phase 1 Fix: Resolve ESLint errors and split client component"
fi

echo ""
echo "✅  All tests green!"
echo "Run 'pnpm dev' and test the login at http://localhost:3000/login"