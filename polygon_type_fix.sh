#!/usr/bin/env bash
set -eu

echo "▶ Fixing polygon coordinate type assertion..."
# Replace both occurrences of polygonCoords[0] with a safe type assertion
sed -i '' 's/polygonCoords\[0\]/polygonCoords[0] as [number, number]/g' apps/web/components/FleetMap.tsx

echo "▶ Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Fix: Type assertion for polygon first coordinate"
fi

echo ""
echo "✅  TypeScript fixed."
echo "1. Stop your dev server (Ctrl+C)."
echo "2. Run 'pnpm dev'."
echo "3. Go to the map and click '+ Draw Geofence'."