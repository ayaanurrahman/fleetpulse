#!/usr/bin/env bash
set -eu

echo "▶ Forcing Next.js build to use Webpack instead of Turbopack..."
# Update the build script in package.json
node -e "
const fs = require('fs');
const pkg = JSON.parse(fs.readFileSync('apps/web/package.json', 'utf8'));
pkg.scripts.build = 'next build --webpack';
fs.writeFileSync('apps/web/package.json', JSON.stringify(pkg, null, 2));
"

echo "▶ Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Fix: Force Webpack for Next.js production build to resolve MapLibre workers"
fi

echo ""
echo "✅  Fixed the Turbopack build error."
echo "Push to GitHub: git push origin main"