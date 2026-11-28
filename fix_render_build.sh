#!/usr/bin/env bash
set -eu

echo "▶ 1. Updating packages/shared to build to dist..."
cat > packages/shared/package.json <<'EOF'
{
  "name": "@fleetpulse/shared",
  "version": "0.0.0",
  "private": true,
  "type": "module",
  "main": "./dist/index.js",
  "types": "./dist/index.d.ts",
  "exports": {
    ".": {
      "types": "./dist/index.d.ts",
      "import": "./dist/index.js"
    }
  },
  "scripts": {
    "build": "tsc -p tsconfig.json",
    "lint": "eslint .",
    "typecheck": "tsc --noEmit",
    "test": "vitest run",
    "clean": "rm -rf dist .turbo"
  },
  "dependencies": {
    "zod": "^3.23.8"
  },
  "devDependencies": {
    "typescript": "5.5.4",
    "vitest": "2.1.2"
  }
}
EOF

echo "▶ 2. Allowing TS to emit files for the shared package..."
cat > packages/shared/tsconfig.json <<'EOF'
{
  "extends": "../../tsconfig.base.json",
  "compilerOptions": {
    "outDir": "dist",
    "rootDir": "src",
    "composite": true
  },
  "include": ["src/**/*"]
}
EOF

echo "▶ 3. Updating Turbo to build shared before ingest..."
# Ensure ingest depends on shared build
cat > turbo.json <<'EOF'
{
  "$schema": "https://turbo.build/schema.json",
  "tasks": {
    "build": {
      "dependsOn": ["^build"],
      "outputs": ["dist/**", ".next/**", "!.next/cache/**"]
    },
    "dev": { "cache": false, "persistent": true },
    "lint": {},
    "typecheck": { "dependsOn": ["^typecheck"] },
    "test": {},
    "clean": { "cache": false }
  }
}
EOF

echo "▶ 4. Building locally to verify..."
pnpm build

echo "✅  Build successful!"
echo "Now run:"
echo "git add ."
echo "git commit -m 'Fix: Build shared package to dist for production'"
echo "git push origin main"