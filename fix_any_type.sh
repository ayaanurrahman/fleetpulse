#!/usr/bin/env bash
set -eu

echo "▶ Fixing the 'any' type in DeviceList..."
# We only need to replace the 'any' with a strict type for the broadcast payload
sed -i '' 's/socket.on('\''device_created'\'', (data: any) => {/socket.on('\''device_created'\'', (data: { _id: string; name: string; imeiLikeId: string }) => {/' apps/web/app/dashboard/devices/DeviceList.tsx

echo "▶ Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Fix: Strictly type device_created socket payload"
fi

echo ""
echo "✅  ESLint is finally green."
echo "1. Stop your dev server (Ctrl+C)."
echo "2. Run 'pnpm dev'."
echo "3. Refresh the dashboard."