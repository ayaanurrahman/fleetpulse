#!/usr/bin/env bash
set -eu

echo "▶ Restoring zod dependency to shared package..."
cat > packages/shared/package.json <<'EOF'
{
  "name": "@fleetpulse/shared",
  "version": "0.0.0",
  "private": true,
  "type": "module",
  "main": "./src/index.ts",
  "types": "./src/index.ts",
  "dependencies": {
    "zod": "^3.23.8"
  }
}
EOF

echo "▶ Updating lockfile..."
pnpm install

echo "✅  Done. Now push to GitHub:"
echo "git add ."
echo "git commit -m 'Fix: Restore zod dependency to shared package for Vercel build'"
echo "git push origin main"