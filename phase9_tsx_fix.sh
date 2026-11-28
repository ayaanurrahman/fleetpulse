#!/usr/bin/env bash
set -eu

echo "▶ Re-adding tsx to the web workspace..."
pnpm --filter @fleetpulse/web add -D tsx

echo "▶ Verifying the seed script works..."
export $(grep -v '^#' .env | xargs)
pnpm --filter @fleetpulse/web exec tsx scripts/seed.ts

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Fix: Add missing tsx devDependency to web for CI seed script"
fi

echo ""
echo "✅  tsx added."
echo "Push to GitHub: git push origin main"