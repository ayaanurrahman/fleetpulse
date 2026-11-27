#!/usr/bin/env bash
set -eu

echo "▶ 1. Ensuring Docker database is running..."
docker compose up -d
echo "   Waiting 3 seconds for Mongo to wake up..."
sleep 3

echo "▶ 2. Creating .env if missing..."
touch .env
if ! grep -q "JWT_SECRET" .env; then
  echo "JWT_SECRET=super-secret-access-token-key-change-in-prod" >> .env
  echo "JWT_REFRESH_SECRET=super-secret-refresh-token-key-change-in-prod" >> .env
fi
cp .env apps/web/.env.local

echo "▶ 3. Installing missing web dependencies..."
# Add mongodb and zod to the Next.js app
pnpm --filter @fleetpulse/web add mongodb zod

echo "▶ 4. Fixing TypeScript type error in auth.ts..."
cat > apps/web/lib/auth.ts <<'EOF'
import { SignJWT, jwtVerify, JWTPayload } from 'jose';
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
  return new SignJWT(payload as unknown as JWTPayload)
    .setProtectedHeader({ alg: 'HS256' })
    .setIssuedAt()
    .setExpirationTime('15m')
    .sign(accessSecret);
}

export async function signRefreshToken(payload: TokenPayload) {
  return new SignJWT(payload as unknown as JWTPayload)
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

echo "▶ 5. Running database seed..."
export $(grep -v '^#' .env | xargs)
pnpm --filter @fleetpulse/web exec tsx scripts/seed.ts

echo "▶ 6. Validating types and linting..."``
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Phase 1 Fix: Deps, TS types, and Env"
fi

echo ""
echo "✅  Phase 1 successfully patched!"
echo "Run 'pnpm dev' and test the login at http://localhost:3000/login"