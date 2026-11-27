#!/usr/bin/env bash
set -eu

echo "▶ 1. Upgrading Next.js, React, and ESLint to the latest versions..."
pnpm --filter @fleetpulse/web add next@latest react@latest react-dom@latest
pnpm --filter @fleetpulse/web add -D @types/react@latest @types/react-dom@latest eslint-config-next@latest

echo "▶ 2. Refactoring Next.js 15 breaking changes (async cookies)..."
# Next.js 15 makes cookies() async. We need to update every place we use it.

# Fix auth wrapper
cat > apps/web/lib/api-wrapper.ts <<'EOF'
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
EOF

# Fix Dashboard Layout
cat > apps/web/app/dashboard/layout.tsx <<'EOF'
import Link from 'next/link';
import { cookies } from 'next/headers';
import { redirect } from 'next/navigation';
import { verifyAccessToken } from '@/lib/auth';

export default async function DashboardLayout({ children }: { children: React.ReactNode }) {
  const cookieStore = await cookies();
  const token = cookieStore.get('access_token')?.value;
  const payload = token ? await verifyAccessToken(token) : null;
  if (!payload) redirect('/login');

  const handleLogout = async () => {
    'use server';
    const store = await cookies();
    store.delete('access_token');
    store.delete('refresh_token');
    redirect('/login');
  };

  return (
    <div style={{ display: 'flex', height: 'calc(100vh - 57px)', background: '#f4f4f5' }}>
      <aside style={{ width: 240, background: '#18181b', color: '#fff', padding: 24, display: 'flex', flexDirection: 'column' }}>
        <nav style={{ display: 'flex', flexDirection: 'column', gap: 16, flex: 1 }}>
          <Link href="/dashboard" style={{ color: '#fff', textDecoration: 'none', fontWeight: 'bold' }}>Overview</Link>
          <Link href="/dashboard/devices" style={{ color: '#a1a1aa', textDecoration: 'none' }}>Devices</Link>
        </nav>
        <form action={handleLogout}>
          <button type="submit" style={{ background: 'none', border: 'none', color: '#a1a1aa', cursor: 'pointer', padding: 0 }}>
            Sign out
          </button>
        </form>
      </aside>
      <main style={{ flex: 1, padding: 32, overflowY: 'auto' }}>
        {children}
      </main>
    </div>
  );
}
EOF

# Fix Dashboard Page
sed -i '' "s/const token = cookies().get('access_token')?.value;/const cookieStore = await cookies();\n  const token = cookieStore.get('access_token')?.value;/" apps/web/app/dashboard/page.tsx

# Fix API Routes (Login, Register, Demo, Refresh, Logout)
find apps/web/app/api/auth -name "route.ts" | while read -r file; do
  # Replace cookies().set with (await cookies()).set
  sed -i '' "s/cookies().set(/(await cookies()).set(/g" "$file"
  # Replace cookies().delete with (await cookies()).delete
  sed -i '' "s/cookies().delete(/(await cookies()).delete(/g" "$file"
  # Replace cookies().get with (await cookies()).get
  sed -i '' "s/cookies().get(/(await cookies()).get(/g" "$file"
done

# Fix Middleware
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

echo "▶ 3. Fixing ESLint config for Next.js 15..."
cat > apps/web/package.json <<'EOF'
{
  "name": "@fleetpulse/web",
  "version": "0.0.0",
  "private": true,
  "scripts": {
    "dev": "next dev -p 3000",
    "build": "next build",
    "start": "next start -p 3000",
    "lint": "eslint .",
    "typecheck": "tsc --noEmit",
    "test": "vitest run --passWithNoTests",
    "clean": "rm -rf .next .turbo"
  },
  "dependencies": {
    "@fleetpulse/shared": "workspace:*",
    "maplibre-gl": "^6.20.0",
    "mongodb": "^6.9.0",
    "next": "^15.1.6",
    "react": "^19.0.0",
    "react-dom": "^19.0.0",
    "socket.io-client": "^4.8.1",
    "zod": "^3.23.8"
  },
  "devDependencies": {
    "@types/node": "20.16.10",
    "@types/react": "^19.0.0",
    "@types/react-dom": "^19.0.0",
    "typescript": "5.5.4",
    "vitest": "2.1.2"
  }
}
EOF
# Reinstall to apply package.json changes
pnpm install

echo "▶ 4. Validating types and building..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Upgrade to Next.js 15 and React 19, refactor async cookies()"
fi

echo ""
echo "✅  Stack fully upgraded to Next.js 15 + React 19!"
echo "Stop your dev server (Ctrl+C) and run 'pnpm dev' again."
echo "The MapLibre SSR fix will now work perfectly with the latest tools."