#!/usr/bin/env bash
set -eu

echo "▶ Fixing ESLint errors in Phase 5..."

# 1. Remove unused ObjectId in overview API
sed -i '' "/import { ObjectId } from 'mongodb';/d" apps/web/app/api/overview/route.ts

# 2. Remove unused ObjectId in dashboard page
sed -i '' "/import { ObjectId } from 'mongodb';/d" apps/web/app/dashboard/page.tsx

# 3. Fix 'any' type in OverviewCards.tsx
cat > apps/web/components/OverviewCards.tsx <<'EOF'
'use client';
import { useEffect, useState } from 'react';
import { io } from 'socket.io-client';

type Stats = { onlineCount: number; totalDevices: number; avgSpeed: number; distanceToday: string; openAlerts: number };

// Define the strict type for the socket payload
type TelemetryEvent = {
  speed: number;
};

export function OverviewCards({ initialStats }: { initialStats: Stats }) {
  const [stats, setStats] = useState(initialStats);

  useEffect(() => {
    const socket = io('http://localhost:9091', { withCredentials: true });
    
    socket.on('telemetry', (data: TelemetryEvent) => {
      // Simple live update for avg speed
      setStats(prev => ({
        ...prev,
        avgSpeed: Math.round((prev.avgSpeed * 0.9) + (data.speed * 0.1)), // Smooth average
      }));
    });

    return () => { socket.disconnect(); };
  }, []);

  const cardStyle = { flex: 1, background: '#fff', padding: 24, borderRadius: 8, boxShadow: '0 1px 3px rgba(0,0,0,0.1)' };
  const labelStyle = { margin: 0, color: '#71717a', fontSize: 13, textTransform: 'uppercase' as const, letterSpacing: '0.05em' };
  const valueStyle = { margin: '8px 0 0 0', fontSize: 28, fontWeight: 'bold' };

  return (
    <div style={{ display: 'flex', gap: 16, marginBottom: 32 }}>
      <div style={cardStyle}>
        <p style={labelStyle}>Online</p>
        <p style={valueStyle}>{stats.onlineCount} <span style={{ fontSize: 16, color: '#a1a1aa', fontWeight: 'normal' }}>/ {stats.totalDevices}</span></p>
      </div>
      <div style={cardStyle}>
        <p style={labelStyle}>Avg Speed</p>
        <p style={valueStyle}>{stats.avgSpeed} <span style={{ fontSize: 16, color: '#a1a1aa', fontWeight: 'normal' }}>km/h</span></p>
      </div>
      <div style={cardStyle}>
        <p style={labelStyle}>Distance Today</p>
        <p style={valueStyle}>{stats.distanceToday}</p>
      </div>
      <div style={cardStyle}>
        <p style={labelStyle}>Open Alerts</p>
        <p style={{ ...valueStyle, color: stats.openAlerts > 0 ? '#ef4444' : '#18181b' }}>{stats.openAlerts}</p>
      </div>
    </div>
  );
}
EOF

echo "▶ Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Phase 5 Fix: Resolve ESLint any-types and unused imports"
fi

echo ""
echo "✅  Phase 5 completely green!"
echo "Run 'pnpm dev' and go to http://localhost:3000/dashboard"