#!/usr/bin/env bash
set -eu

echo "▶ 1. Pulling the absolute latest packages dynamically..."
# Pull latest React, Next.js, and types
pnpm --filter @fleetpulse/web add next@latest react@latest react-dom@latest
pnpm --filter @fleetpulse/web add -D @types/react@latest @types/react-dom@latest @types/node@latest

# Ensure map and auth deps are intact
pnpm --filter @fleetpulse/web add maplibre-gl@latest socket.io-client@latest mongodb@latest zod@latest jose@latest bcryptjs@latest
pnpm --filter @fleetpulse/web add -D @types/bcryptjs@latest

echo "▶ 2. Patching Next.js config for MapLibre Web Workers..."
# We must tell Next.js to transpile maplibre-gl so the workers build correctly
cat > apps/web/next.config.mjs <<'EOF'
/** @type {import('next').NextConfig} */
const nextConfig = {
  reactStrictMode: true,
  transpilePackages: ['@fleetpulse/shared', 'maplibre-gl'],
  eslint: { ignoreDuringBuilds: true },
};

export default nextConfig;
EOF

echo "▶ 3. Forcing Next.js to use Webpack (Turbopack breaks MapLibre workers)..."
# We edit package.json using node to safely update the dev script
node -e "
const fs = require('fs');
const pkg = JSON.parse(fs.readFileSync('apps/web/package.json', 'utf8'));
pkg.scripts.dev = 'next dev --webpack -p 3000';
fs.writeFileSync('apps/web/package.json', JSON.stringify(pkg, null, 2));
"

echo "▶ 4. Re-installing fresh..."
pnpm install

echo "▶ 5. Validating types and building..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Fix: Force Webpack for MapLibre workers, pull absolute latest packages"
fi

echo ""
echo "✅  Packages updated to absolute latest. Webpack enabled."
echo "Stop your dev server (Ctrl+C), run 'pnpm dev', and refresh the dashboard."