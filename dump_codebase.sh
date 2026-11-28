#!/usr/bin/env bash
echo "=================== ROOT package.json ==================="
cat package.json
echo -e "\n=================== pnpm-workspace.yaml ==================="
cat pnpm-workspace.yaml
echo -e "\n=================== packages/shared/package.json ==================="
cat packages/shared/package.json
echo -e "\n=================== apps/web/package.json ==================="
cat apps/web/package.json
echo -e "\n=================== apps/ingest/package.json ==================="
cat apps/ingest/package.json
echo -e "\n=================== apps/web/next.config.mjs ==================="
cat apps/web/next.config.mjs
echo -e "\n=================== tsconfig.base.json ==================="
cat tsconfig.base.json