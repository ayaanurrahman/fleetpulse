#!/usr/bin/env bash
set -eu

echo "▶ Fixing strict null check in the downsampling loop..."
cat > apps/web/app/api/history/route.ts <<'EOF'
import { NextResponse } from 'next/server';
import { db } from '@/lib/db';
import { withAuth } from '@/lib/api-wrapper';

export const GET = withAuth(['admin', 'operator', 'viewer'], async (req, user) => {
  const { searchParams } = new URL(req.url);
  const deviceId = searchParams.get('deviceId');
  const start = searchParams.get('start');
  const end = searchParams.get('end');

  if (!deviceId || !start || !end) {
    return NextResponse.json({ error: 'Missing parameters' }, { status: 400 });
  }

  // Fetch raw data from MongoDB
  const docs = await db.collection('telemetry')
    .find({
      'meta.deviceId': deviceId,
      'meta.orgId': user.orgId,
      timestamp: { $gte: new Date(start), $lte: new Date(end) },
    })
    .sort({ timestamp: 1 })
    .toArray();

  if (docs.length === 0) return NextResponse.json([]);

  // Downsampling: If we have more than 500 points, bucket them by time
  // so 24h of data doesn't kill the browser.
  const MAX_POINTS = 500;
  if (docs.length <= MAX_POINTS) {
    return NextResponse.json(docs.map(d => ({
      timestamp: d.timestamp,
      lat: d.lat,
      lng: d.lng,
      speed: d.speed,
      voltage: d.voltage
    })));
  }

  const bucketSize = Math.ceil(docs.length / MAX_POINTS);
  const downsampled = [];
  
  for (let i = 0; i < docs.length; i += bucketSize) {
    const chunk = docs.slice(i, i + bucketSize);
    const representative = chunk[0];
    
    // SAFE GUARD: Satisfy TypeScript's strict null checks
    if (!representative) continue; 

    downsampled.push({
      timestamp: representative.timestamp,
      lat: representative.lat,
      lng: representative.lng,
      speed: representative.speed,
      voltage: representative.voltage
    });
  }

  return NextResponse.json(downsampled);
});
EOF

echo "▶ Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Fix: Strict null check on downsampling representative"
fi

echo ""
echo "✅  Phase 7 completely green."
echo "1. Stop your dev server (Ctrl+C)."
echo "2. Run 'pnpm dev'."
echo "3. Go to http://localhost:3000/dashboard/history"