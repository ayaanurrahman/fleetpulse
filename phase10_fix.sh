#!/usr/bin/env bash
set -eu

echo "▶ Fixing strict index access in Teltonika files..."
# Use readUInt8 to guarantee a number is returned
sed -i '' 's/crc \^= data\[i\];/crc ^= data.readUInt8(i);/' apps/simulator/src/teltonika.ts
sed -i '' 's/const codecId = dataField\[0\];/const codecId = dataField.readUInt8(0);/' apps/ingest/src/teltonika.ts

echo "▶ Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Fix: Use readUInt8 to satisfy noUncheckedIndexedAccess in Teltonika"
fi

echo ""
echo "✅  Teltonika fixes applied."
echo "1. Stop your dev server (Ctrl+C)."
echo "2. Run 'pnpm dev'."
echo "3. In a new terminal: pnpm --filter @fleetpulse/simulator teltonika"