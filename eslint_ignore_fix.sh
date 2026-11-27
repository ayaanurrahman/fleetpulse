#!/usr/bin/env bash
set -eu

echo "▶ 1. Telling ESLint to ignore Next.js auto-generated files..."
cat > eslint.config.mjs <<'EOF'
import js from '@eslint/js';
import tseslint from 'typescript-eslint';

export default tseslint.config(
  {
    ignores: [
      '**/node_modules/**',
      '**/.next/**',
      '**/dist/**',
      '**/.turbo/**',
      '**/coverage/**',
      '**/playwright-report/**',
      '**/test-results/**',
      '**/next-env.d.ts', // <-- Added: Next.js auto-generates this
    ],
  },
  js.configs.recommended,
  ...tseslint.configs.recommended,
  {
    files: ['**/*.ts', '**/*.tsx'],
    languageOptions: { ecmaVersion: 2022, sourceType: 'module' },
    rules: {
      '@typescript-eslint/no-unused-vars': ['warn', { argsIgnorePattern: '^_' }],
    },
  },
);
EOF

echo "▶ 2. Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Fix: Ignore next-env.d.ts in ESLint config"
fi

echo ""
echo "✅  FINALLY GREEN."
echo "Stop your dev server (Ctrl+C), run 'pnpm dev', and go to http://localhost:3000/dashboard"