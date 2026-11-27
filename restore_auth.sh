#!/usr/bin/env bash
set -eu

echo "▶ Restoring accidentally deleted Auth dependencies..."
pnpm --filter @fleetpulse/web add jose bcryptjs
pnpm --filter @fleetpulse/web add -D @types/bcryptjs

echo "▶ Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Fix: Restore missing Auth dependencies after Next.js 15 upgrade"
fi

echo ""
echo "✅  Dependencies restored."
echo "Run 'pnpm dev' and go to http://localhost:3000/dashboard"