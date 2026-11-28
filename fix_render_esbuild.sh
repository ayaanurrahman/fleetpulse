#!/usr/bin/env bash
set -eu

echo "▶ 1. Reverting shared to use raw TS (Next.js and esbuild handle this natively)..."
cat > packages/shared/package.json <<'EOF'
{
  "name": "@fleetpulse/shared",
  "version": "0.0.0",
  "private": true,
  "type": "module",
  "main": "./src/index.ts",
  "types": "./src/index.ts"
}
EOF

echo "▶ 2. Switching ingest to esbuild for bulletproof production builds..."
pnpm --filter @fleetpulse/ingest add -D esbuild
node -e "
const fs = require('fs');
const pkg = JSON.parse(fs.readFileSync('apps/ingest/package.json', 'utf8'));
// Use esbuild to bundle the app and inline the shared workspace package
pkg.scripts.build = 'esbuild src/index.ts --bundle --platform=node --format=esm --outfile=dist/index.js --external:mongodb --external:mqtt --external:socket.io --external:jose --external:zod --external:dotenv';
fs.writeFileSync('apps/ingest/package.json', JSON.stringify(pkg, null, 2));
"

echo "▶ 3. Updating lockfile..."
pnpm install

echo "▶ 4. Testing local build..."
pnpm --filter @fleetpulse/ingest build

echo "✅  Build successful!"
echo "Now push to GitHub:"
echo "git add ."
echo "git commit -m 'Fix: Use esbuild for ingest production build'"
echo "git push origin main"