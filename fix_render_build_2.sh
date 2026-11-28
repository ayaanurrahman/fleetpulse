#!/usr/bin/env bash
set -eu

echo "▶ Updating apps/ingest build script to build shared first..."
node -e "
const fs = require('fs');
const pkg = JSON.parse(fs.readFileSync('apps/ingest/package.json', 'utf8'));
// Force the build script to build the shared workspace package before compiling ingest
pkg.scripts.build = 'pnpm --filter @fleetpulse/shared build && tsc -p tsconfig.json';
fs.writeFileSync('apps/ingest/package.json', JSON.stringify(pkg, null, 2));
"

echo "▶ Updating lockfile..."
pnpm install

echo "▶ Verifying local build..."
pnpm --filter @fleetpulse/ingest build

echo "✅  Build successful!"
echo "Now run:"
echo "git add ."
echo "git commit -m 'Fix: Build shared package inside ingest build script for Render'"
echo "git push origin main"