#!/usr/bin/env bash
###############################################################################
# FleetPulse — Phase 1 bootstrap
# Auth, Organisations, Roles (F1), JWT Rotation, and Seed Script
#
# Run from inside the `fleetpulse` root directory.
###############################################################################

set -eu
set -o pipefail

if [ ! -d "apps/web" ]; then
  echo "✗ Error: Run this script from the root of the fleetpulse directory."
  exit 1
fi

echo "▶ Installing Auth dependencies in @fleetpulse/web..."
pnpm --filter @fleetpulse/web add jose bcryptjs
pnpm --filter @fleetpulse/web add -D @types/bcryptjs tsx

echo "▶ Setting up environment variables..."
# Add secrets to the root .env
if ! grep -q "JWT_SECRET" .env; then
  echo "JWT_SECRET=super-secret-access-token-key-change-in-prod" >> .env
  echo "JWT_REFRESH_SECRET=super-secret-refresh-token-key-change-in-prod" >> .env
fi
# Copy to web app so Next.js picks it up natively
cp .env apps/web/.env.local

echo "▶ Creating database and auth utilities..."
mkdir -p apps/web/lib apps/web/app/api/auth/{register,login,refresh,logout,demo,me} apps/web/app/login apps/web/app/dashboard apps/web/scripts

# ─── 1. Database Singleton ───────────────────────────────────────────────────
cat > apps/web/lib/db.ts <<'EOF'
import { MongoClient } from 'mongodb';

const uri = process.env.MONGO_URL || 'mongodb://localhost:27017';
const dbName = process.env.MONGO_DB || 'fleetpulse';

if (!uri) throw new Error('Missing MONGO_URL');

// Prevent multiple connections in Next.js hot-reload
const globalForMongo = global as unknown as { _mongoClient?: MongoClient };
export const client = globalForMongo._mongoClient ?? new MongoClient(uri);

if (process.env.NODE_ENV !== 'production') globalForMongo._mongoClient = client;

export const db = client.db(dbName);
EOF

# ─── 2. Auth Utilities (JWT & Hashing) ───────────────────────────────────────
cat > apps/web/lib/auth.ts <<'EOF'
import { SignJWT, jwtVerify } from 'jose';
import bcrypt from 'bcryptjs';

const accessSecret = new TextEncoder().encode(process.env.JWT_SECRET || 'fallback-secret');
const refreshSecret = new TextEncoder().encode(process.env.JWT_REFRESH_SECRET || 'fallback-refresh');

export type Role = 'admin' | 'operator' | 'viewer';

export interface TokenPayload {
  sub: string; // userId
  orgId: string;
  role: Role;
}

export async function hashPassword(password: string) {
  return bcrypt.hash(password, 10);
}

export async function verifyPassword(password: string, hash: string) {
  return bcrypt.compare(password, hash);
}

export async function signAccessToken(payload: TokenPayload) {
  return new SignJWT(payload)
    .setProtectedHeader({ alg: 'HS256' })
    .setIssuedAt()
    .setExpirationTime('15m')
    .sign(accessSecret);
}

export async function signRefreshToken(payload: TokenPayload) {
  return new SignJWT(payload)
    .setProtectedHeader({ alg: 'HS256' })
    .setIssuedAt()
    .setExpirationTime('7d')
    .sign(refreshSecret);
}

export async function verifyAccessToken(token: string) {
  try {
    const { payload } = await jwtVerify(token, accessSecret);
    return payload as unknown as TokenPayload;
  } catch {
    return null;
  }
}

export async function verifyRefreshToken(token: string) {
  try {
    const { payload } = await jwtVerify(token, refreshSecret);
    return payload as unknown as TokenPayload;
  } catch {
    return null;
  }
}
EOF

# ─── 3. API Route Wrapper (Role Enforcement) ────────────────────────────────
cat > apps/web/lib/api-wrapper.ts <<'EOF'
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
EOF

# ─── 4. API Routes ───────────────────────────────────────────────────────────

# POST /api/auth/register
cat > apps/web/app/api/auth/register/route.ts <<'EOF'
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

    cookies().set('access_token', accessToken, { httpOnly: true, secure: process.env.NODE_ENV === 'production', path: '/', maxAge: 15 * 60 });
    cookies().set('refresh_token', refreshToken, { httpOnly: true, secure: process.env.NODE_ENV === 'production', path: '/', maxAge: 7 * 24 * 60 * 60 });

    return NextResponse.json({ success: true, orgId });
  } catch (error) {
    return NextResponse.json({ error: 'Invalid request' }, { status: 400 });
  }
}
EOF

# POST /api/auth/login
cat > apps/web/app/api/auth/login/route.ts <<'EOF'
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

    cookies().set('access_token', accessToken, { httpOnly: true, secure: process.env.NODE_ENV === 'production', path: '/', maxAge: 15 * 60 });
    cookies().set('refresh_token', refreshToken, { httpOnly: true, secure: process.env.NODE_ENV === 'production', path: '/', maxAge: 7 * 24 * 60 * 60 });

    return NextResponse.json({ success: true, role: user.role });
  } catch (error) {
    return NextResponse.json({ error: 'Invalid request' }, { status: 400 });
  }
}
EOF

# POST /api/auth/demo
cat > apps/web/app/api/auth/demo/route.ts <<'EOF'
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

  cookies().set('access_token', accessToken, { httpOnly: true, secure: process.env.NODE_ENV === 'production', path: '/', maxAge: 15 * 60 });
  cookies().set('refresh_token', refreshToken, { httpOnly: true, secure: process.env.NODE_ENV === 'production', path: '/', maxAge: 7 * 24 * 60 * 60 });

  return NextResponse.json({ success: true });
}
EOF

# POST /api/auth/refresh
cat > apps/web/app/api/auth/refresh/route.ts <<'EOF'
import { NextRequest, NextResponse } from 'next/server';
import { cookies } from 'next/headers';
import { verifyRefreshToken, signAccessToken, signRefreshToken } from '@/lib/auth';

export async function POST(req: NextRequest) {
  const refreshToken = cookies().get('refresh_token')?.value;
  if (!refreshToken) return NextResponse.json({ error: 'No refresh token' }, { status: 401 });

  const payload = await verifyRefreshToken(refreshToken);
  if (!payload) return NextResponse.json({ error: 'Invalid refresh token' }, { status: 401 });

  // Rotate tokens
  const newPayload = { sub: payload.sub, orgId: payload.orgId, role: payload.role };
  const newAccess = await signAccessToken(newPayload);
  const newRefresh = await signRefreshToken(newPayload);

  cookies().set('access_token', newAccess, { httpOnly: true, secure: process.env.NODE_ENV === 'production', path: '/', maxAge: 15 * 60 });
  cookies().set('refresh_token', newRefresh, { httpOnly: true, secure: process.env.NODE_ENV === 'production', path: '/', maxAge: 7 * 24 * 60 * 60 });

  return NextResponse.json({ success: true });
}
EOF

# POST /api/auth/logout
cat > apps/web/app/api/auth/logout/route.ts <<'EOF'
import { NextResponse } from 'next/server';
import { cookies } from 'next/headers';

export async function POST() {
  cookies().delete('access_token');
  cookies().delete('refresh_token');
  return NextResponse.json({ success: true });
}
EOF

# GET /api/auth/me (Protected by withAuth)
cat > apps/web/app/api/auth/me/route.ts <<'EOF'
import { NextResponse } from 'next/server';
import { withAuth } from '@/lib/api-wrapper';
import { db } from '@/lib/db';
import { ObjectId } from 'mongodb';

export const GET = withAuth(['admin', 'operator', 'viewer'], async (req, user) => {
  const dbUser = await db.collection('users').findOne({ _id: new ObjectId(user.sub) });
  const org = await db.collection('orgs').findOne({ _id: new ObjectId(user.orgId) });
  
  return NextResponse.json({
    user: { email: dbUser?.email, role: dbUser?.role },
    org: { name: org?.name },
  });
});
EOF

# ─── 5. Next.js Middleware (Protect pages) ──────────────────────────────────
cat > apps/web/middleware.ts <<'EOF'
import { NextResponse } from 'next/server';
import type { NextRequest } from 'next/server';
import { verifyAccessToken } from '@/lib/auth';

export async function middleware(request: NextRequest) {
  const token = request.cookies.get('access_token')?.value;
  const isAuthPage = request.nextUrl.pathname.startsWith('/login');
  const isProtectedPage = request.nextUrl.pathname.startsWith('/dashboard');

  const user = token ? await verifyAccessToken(token) : null;

  if (isProtectedPage && !user) {
    return NextResponse.redirect(new URL('/login', request.url));
  }

  if (isAuthPage && user) {
    return NextResponse.redirect(new URL('/dashboard', request.url));
  }

  return NextResponse.next();
}

export const config = {
  matcher: ['/dashboard/:path*', '/login'],
};
EOF

# ─── 6. Seed Script ─────────────────────────────────────────────────────────
cat > apps/web/scripts/seed.ts <<'EOF'
import { MongoClient, ObjectId } from 'mongodb';
import bcrypt from 'bcryptjs';

const uri = process.env.MONGO_URL || 'mongodb://localhost:27017';
const dbName = process.env.MONGO_DB || 'fleetpulse';

async function seed() {
  const client = new MongoClient(uri);
  await client.connect();
  const db = client.db(dbName);

  console.log('Seeding database...');

  // Clean up existing demo data
  await db.collection('users').deleteMany({ email: { $in: ['demo@fleetpulse.com', 'operator@fleetpulse.com', 'viewer@fleetpulse.com'] } });
  
  let org = await db.collection('orgs').findOne({ name: 'Demo Fleet' });
  if (!org) {
    const res = await db.collection('orgs').insertOne({ name: 'Demo Fleet', createdAt: new Date() });
    org = { _id: res.insertedId, name: 'Demo Fleet' };
  }

  const passwordHash = await bcrypt.hash('password123', 10);

  await db.collection('users').insertMany([
    { orgId: org._id.toString(), email: 'demo@fleetpulse.com', passwordHash, role: 'admin', createdAt: new Date() },
    { orgId: org._id.toString(), email: 'operator@fleetpulse.com', passwordHash, role: 'operator', createdAt: new Date() },
    { orgId: org._id.toString(), email: 'viewer@fleetpulse.com', passwordHash, role: 'viewer', createdAt: new Date() },
  ]);

  console.log('✅ Demo data seeded successfully.');
  console.log('Try Demo login: demo@fleetpulse.com / password123');
  await client.close();
}

seed().catch(console.error);
EOF

# ─── 7. UI Pages ────────────────────────────────────────────────────────────

# Update layout to add a basic Navbar
cat > apps/web/app/layout.tsx <<'EOF'
import type { ReactNode } from 'react';
import './globals.css';

export const metadata = {
  title: 'FleetPulse',
  description: 'Real-time IoT fleet dashboard',
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en">
      <body style={{ margin: 0, fontFamily: 'system-ui, sans-serif', background: '#f9f9f9' }}>
        <header style={{ background: '#fff', padding: '16px 32px', borderBottom: '1px solid #ddd' }}>
          <strong>FleetPulse</strong>
        </header>
        <main style={{ padding: 32 }}>{children}</main>
      </body>
    </html>
  );
}
EOF

touch apps/web/app/globals.css

# Update Home Page
cat > apps/web/app/page.tsx <<'EOF'
import Link from 'next/link';

export default function Home() {
  return (
    <div>
      <h1>Welcome to FleetPulse</h1>
      <p>Phase 1: Auth & Organisations is complete.</p>
      <div style={{ marginTop: 20, display: 'flex', gap: 16 }}>
        <Link href="/login" style={{ padding: '10px 20px', background: '#000', color: '#fff', textDecoration: 'none', borderRadius: 6 }}>Log In</Link>
      </div>
    </div>
  );
}
EOF

# Login Page
cat > apps/web/app/login/page.tsx <<'EOF'
'use client';
import { useState } from 'react';
import { useRouter } from 'next/navigation';

export default function LoginPage() {
  const router = useRouter();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [error, setError] = useState('');

  const handleLogin = async (e: React.FormEvent) => {
    e.preventDefault();
    setError('');
    const res = await fetch('/api/auth/login', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email, password }),
    });
    if (res.ok) {
      router.push('/dashboard');
      router.refresh();
    } else {
      const data = await res.json();
      setError(data.error || 'Login failed');
    }
  };

  const handleDemo = async () => {
    setError('');
    const res = await fetch('/api/auth/demo', { method: 'POST' });
    if (res.ok) {
      router.push('/dashboard');
      router.refresh();
    } else {
      setError('Demo user not found. Run: pnpm --filter @fleetpulse/web exec tsx scripts/seed.ts');
    }
  };

  return (
    <div style={{ maxWidth: 400 }}>
      <h2>Log In</h2>
      {error && <p style={{ color: 'red', fontSize: 14 }}>{error}</p>}
      <form onSubmit={handleLogin} style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
        <input type="email" placeholder="Email" value={email} onChange={e => setEmail(e.target.value)} required style={{ padding: 8 }} />
        <input type="password" placeholder="Password" value={password} onChange={e => setPassword(e.target.value)} required style={{ padding: 8 }} />
        <button type="submit" style={{ padding: 10, background: '#000', color: '#fff', border: 'none', borderRadius: 6 }}>Log In</button>
      </form>
      <hr style={{ margin: '24px 0' }} />
      <button onClick={handleDemo} style={{ width: '100%', padding: 10, background: 'transparent', border: '1px solid #000', borderRadius: 6 }}>Try Demo</button>
    </div>
  );
}
EOF

# Dashboard Page
cat > apps/web/app/dashboard/page.tsx <<'EOF'
import { cookies } from 'next/headers';
import { redirect } from 'next/navigation';
import { db } from '@/lib/db';
import { verifyAccessToken } from '@/lib/auth';
import { ObjectId } from 'mongodb';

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
        <p>Let's verify the <code>/api/auth/me</code> route with role enforcement.</p>
        <MeFetcher />
      </div>
    </div>
  );
}

// Client component to test the protected API
'use client';
import { useEffect, useState } from 'react';
function MeFetcher() {
  const [data, setData] = useState<any>(null);
  useEffect(() => {
    fetch('/api/auth/me').then(r => r.json()).then(setData);
  }, []);
  return <pre style={{ fontSize: 12 }}>{data ? JSON.stringify(data, null, 2) : 'Loading...'}</pre>;
}
EOF

# ─── 8. Tests ───────────────────────────────────────────────────────────────

# Unit test for auth utils
cat > apps/web/lib/auth.test.ts <<'EOF'
import { describe, it, expect } from 'vitest';
import { hashPassword, verifyPassword, signAccessToken, verifyAccessToken } from './auth';

describe('Auth Utilities', () => {
  it('hashes and verifies passwords', async () => {
    const hash = await hashPassword('password123');
    expect(await verifyPassword('password123', hash)).toBe(true);
    expect(await verifyPassword('wrong', hash)).toBe(false);
  });

  it('signs and verifies access tokens', async () => {
    const payload = { sub: '123', orgId: 'org1', role: 'admin' as const };
    const token = await signAccessToken(payload);
    const verified = await verifyAccessToken(token);
    expect(verified?.sub).toBe('123');
    expect(verified?.role).toBe('admin');
  });
});
EOF

# Playwright E2E test for demo login
cat > e2e/auth.spec.ts <<'EOF'
import { test, expect } from '@playwright/test';

test('Try Demo login grants access to dashboard', async ({ page }) => {
  await page.goto('/login');
  await page.getByRole('button', { name: 'Try Demo' }).click();
  
  // Should redirect to dashboard
  await expect(page).toHaveURL(/.*dashboard/);
  await expect(page.getByRole('heading', { name: 'Dashboard' })).toBeVisible();
  
  // Check role enforcement output
  await expect(page.getByText('admin')).toBeVisible();
});
EOF

# ─── 9. Execute setup ───────────────────────────────────────────────────────
echo "▶ Running database seed..."
# Load env vars for the seed script
export $(grep -v '^#' .env | xargs)
pnpm --filter @fleetpulse/web exec tsx scripts/seed.ts

echo "▶ Validating types and linting..."
pnpm typecheck
pnpm lint

echo "▶ Formatting..."
pnpm format

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Phase 1: Auth, Organisations, Roles, JWT Rotation"
fi

echo ""
echo "✅  Phase 1 complete."
echo "To test the UI:"
echo "  1. pnpm dev"
echo "  2. Open http://localhost:3000/login"
echo "  3. Click 'Try Demo'"
echo ""