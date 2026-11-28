#!/usr/bin/env bash
set -eu

echo "▶ 1. Ensure shared package points to dist output..."
cat > packages/shared/package.json <<'EOF'
{
  "name": "@fleetpulse/shared",
  "version": "0.0.0",
  "private": true,
  "type": "module",
  "main": "./dist/index.js",
  "types": "./dist/index.d.ts",
  "exports": {
    ".": {
      "types": "./dist/index.d.ts",
      "import": "./dist/index.js"
    }
  },
  "scripts": {
    "build": "tsc -p tsconfig.json",
    "lint": "eslint .",
    "typecheck": "tsc --noEmit",
    "test": "vitest run",
    "clean": "rm -rf dist .turbo"
  },
  "dependencies": {
    "zod": "^3.23.8"
  },
  "devDependencies": {
    "typescript": "5.5.4",
    "vitest": "2.1.2"
  }
}
EOF

echo "▶ 2. Ensure ingest declares the workspace dependency..."
# Use pnpm to safely add the workspace dependency
pnpm --filter @fleetpulse/ingest add @fleetpulse/shared@workspace:*

echo "▶ 3. Update lockfile..."
pnpm install

echo "✅  Local packages fixed. Now push to GitHub:"
echo "git add ."
echo "git commit -m 'Fix: Ensure shared package builds to dist and is linked in ingest'"
echo "git push origin main"