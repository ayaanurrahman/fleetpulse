#!/usr/bin/env bash
set -eu

echo "▶ 1. Fixing negative heading in MQTT simulator..."
# Adding +360 ensures the modulo never returns a negative number
sed -i '' 's/heading = (heading + (Math.random() - 0.5) \* 20) % 360;/heading = (heading + (Math.random() - 0.5) * 20 + 360) % 360;/' apps/simulator/src/index.ts

echo "▶ 2. Fixing buffer size in Teltonika simulator..."
# The total size is 30 bytes (24 base + 1 event + 1 totalIO + 4 IO data)
sed -i '' 's/const record = Buffer.alloc(24 + 4);/const record = Buffer.alloc(30);/' apps/simulator/src/teltonika.ts

echo "▶ 3. Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Fix: MQTT negative heading wrap and Teltonika buffer allocation size"
fi

echo ""
echo "✅  Runtime fixes applied."
echo "1. Stop your dev server (Ctrl+C)."
echo "2. Run 'pnpm dev'."
echo "3. In a new terminal: pnpm --filter @fleetpulse/simulator teltonika"