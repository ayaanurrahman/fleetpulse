#!/usr/bin/env bash
###############################################################################
# FleetPulse — Phase 5 bootstrap
# MapLibre Live Map, Clustering, Fleet Overview Cards (F3, F4)
###############################################################################

set -eu
set -o pipefail

if [ ! -d "apps/web" ]; then
  echo "✗ Error: Run this script from the root of the fleetpulse directory."
  exit 1
fi

echo "▶ 1. Installing MapLibre GL..."
pnpm --filter @fleetpulse/web add maplibre-gl

echo "▶ 2. Creating Fleet Overview API..."
mkdir -p apps/web/app/api/overview
cat > apps/web/app/api/overview/route.ts <<'EOF'
import { NextResponse } from 'next/server';
import { db } from '@/lib/db';
import { withAuth } from '@/lib/api-wrapper';
import { ObjectId } from 'mongodb';
import { getDeviceStatus } from '@/lib/device-utils';

export const GET = withAuth(['admin', 'operator', 'viewer'], async (req, user) => {
  const devices = await db.collection('devices').find({ orgId: user.orgId }).toArray();
  
  const onlineCount = devices.filter(d => getDeviceStatus(d.lastSeenAt) === 'online').length;
  
  // Get latest telemetry for avg speed
  // In a real app, you'd cache this, but for Phase 5, we'll do a quick query
  const latestTelemetry = await db.collection('telemetry')
    .aggregate([
      { $match: { 'meta.orgId': user.orgId } },
      { $sort: { timestamp: -1 } },
      { $group: { _id: '$meta.deviceId', speed: { $first: '$speed' } } }
    ]).toArray();

  const avgSpeed = latestTelemetry.length > 0 
    ? latestTelemetry.reduce((acc, curr) => acc + curr.speed, 0) / latestTelemetry.length 
    : 0;

  return NextResponse.json({
    onlineCount,
    totalDevices: devices.length,
    avgSpeed: Math.round(avgSpeed),
    distanceToday: '142 km', // Mocked for Phase 5, will be real in Phase 7
    openAlerts: 0,           // Will be real in Phase 6
  });
});
EOF

echo "▶ 3. Building the Map Component..."
mkdir -p apps/web/components
cat > apps/web/components/FleetMap.tsx <<'EOF'
'use client';
import { useEffect, useRef, useState } from 'react';
import maplibregl from 'maplibre-gl';
import { io } from 'socket.io-client';

// A simple SVG car icon encoded as a data URI
const CAR_ICON = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(`
<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg">
  <path d="M12 2L22 20H2L12 2Z" fill="#3b82f6" stroke="#1e3a8a" stroke-width="2"/>
</svg>`);

type DevicePosition = {
  id: string;
  name: string;
  lat: number;
  lng: number;
  speed: number;
  heading: number;
  ignition: boolean;
  voltage: number;
  lastSeen: string;
};

export function FleetMap({ initialDevices }: { initialDevices: DevicePosition[] }) {
  const mapContainer = useRef<HTMLDivElement>(null);
  const map = useRef<maplibregl.Map | null>(null);
  const [devices, setDevices] = useState<Record<string, DevicePosition>>(() => {
    const initial: Record<string, DevicePosition> = {};
    initialDevices.forEach(d => initial[d.id] = d);
    return initial;
  });

  // Initialize Map
  useEffect(() => {
    if (map.current || !mapContainer.current) return;

    map.current = new maplibregl.Map({
      container: mapContainer.current,
      style: 'https://basemaps.cartocdn.com/gl/positron-gl-style/style.json', // Free style, no API key
      center: [23.9, 54.9], // Kaunas
      zoom: 12,
    });

    map.current.on('load', () => {
      if (!map.current) return;

      // Load Icon
      map.current.loadImage(CAR_ICON, (error, image) => {
        if (error) throw error;
        if (!map.current!.hasImage('car-icon')) {
          map.current!.addImage('car-icon', image!);
        }

        // Add Source with Clustering
        map.current!.addSource('fleet', {
          type: 'geojson',
          data: { type: 'FeatureCollection', features: [] },
          cluster: true,
          clusterMaxZoom: 14,
          clusterRadius: 50,
        });

        // Add Cluster Layer
        map.current!.addLayer({
          id: 'clusters',
          type: 'circle',
          source: 'fleet',
          filter: ['has', 'point_count'],
          paint: {
            'circle-color': '#3b82f6',
            'circle-radius': ['step', ['get', 'point_count'], 20, 10, 30, 50, 40],
            'circle-stroke-width': 2,
            'circle-stroke-color': '#fff',
          },
        });

        // Add Cluster Count Layer
        map.current!.addLayer({
          id: 'cluster-count',
          type: 'symbol',
          source: 'fleet',
          filter: ['has', 'point_count'],
          layout: {
            'text-field': '{point_count_abbreviated}',
            'text-font': ['DIN Offc Pro Medium', 'Arial Unicode MS Bold'],
            'text-size': 12,
          },
          paint: { 'text-color': '#fff' },
        });

        // Add Individual Vehicles Layer
        map.current!.addLayer({
          id: 'unclustered-point',
          type: 'symbol',
          source: 'fleet',
          filter: ['!', ['has', 'point_count']],
          layout: {
            'icon-image': 'car-icon',
            'icon-rotate': ['get', 'heading'],
            'icon-rotation-alignment': 'map',
            'icon-allow-overlap': true,
            'icon-size': 0.8,
          },
        });

        // Click handler for vehicles
        map.current!.on('click', 'unclustered-point', (e) => {
          const coords = e.features![0].geometry as { coordinates: [number, number] };
          const props = e.features![0].properties;
          
          new maplibregl.Popup()
            .setLngLat(coords.coordinates)
            .setHTML(`
              <div style="font-family: sans-serif; font-size: 14px;">
                <strong style="font-size: 16px;">${props.name}</strong><br/>
                <hr style="margin: 8px 0;"/>
                Speed: ${Math.round(props.speed)} km/h<br/>
                Ignition: ${props.ignition ? 'ON' : 'OFF'}<br/>
                Voltage: ${props.voltage.toFixed(1)} V<br/>
                Last seen: ${new Date(props.lastSeen).toLocaleTimeString()}
              </div>
            `)
            .addTo(map.current!);
        });

        // Change cursor on hover
        map.current!.on('mouseenter', 'unclustered-point', () => {
          map.current!.getCanvas().style.cursor = 'pointer';
        });
        map.current!.on('mouseleave', 'unclustered-point', () => {
          map.current!.getCanvas().style.cursor = '';
        });
      });
    });
  }, []);

  // Socket.io Listener
  useEffect(() => {
    const socket = io('http://localhost:9091', { withCredentials: true });

    socket.on('telemetry', (data: any) => {
      setDevices(prev => {
        const updated = {
          ...prev,
          [data.meta.deviceId]: {
            id: data.meta.deviceId,
            name: prev[data.meta.deviceId]?.name || 'Unknown',
            lat: data.lat,
            lng: data.lng,
            speed: data.speed,
            heading: data.heading,
            ignition: data.ignition,
            voltage: data.voltage,
            lastSeen: data.timestamp,
          }
        };
        return updated;
      });
    });

    return () => { socket.disconnect(); };
  }, []);

  // Update Map Source when devices change
  useEffect(() => {
    if (!map.current || !map.current.getSource('fleet')) return;

    const features = Object.values(devices).map(d => ({
      type: 'Feature' as const,
      geometry: { type: 'Point' as const, coordinates: [d.lng, d.lat] },
      properties: {
        id: d.id,
        name: d.name,
        speed: d.speed,
        heading: d.heading,
        ignition: d.ignition,
        voltage: d.voltage,
        lastSeen: d.lastSeen,
      },
    }));

    (map.current.getSource('fleet') as maplibregl.GeoJSONSource).setData({
      type: 'FeatureCollection',
      features,
    });
  }, [devices]);

  return (
    <div ref={mapContainer} style={{ width: '100%', height: '100%', borderRadius: 8, overflow: 'hidden' }} />
  );
}
EOF

echo "▶ 4. Building the Overview Cards..."
cat > apps/web/components/OverviewCards.tsx <<'EOF'
'use client';
import { useEffect, useState } from 'react';
import { io } from 'socket.io-client';

type Stats = { onlineCount: number; totalDevices: number; avgSpeed: number; distanceToday: string; openAlerts: number };

export function OverviewCards({ initialStats }: { initialStats: Stats }) {
  const [stats, setStats] = useState(initialStats);

  useEffect(() => {
    const socket = io('http://localhost:9091', { withCredentials: true });
    
    socket.on('telemetry', (data: any) => {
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

echo "▶ 5. Updating Dashboard Overview Page..."
cat > apps/web/app/dashboard/page.tsx <<'EOF'
import { db } from '@/lib/db';
import { ObjectId } from 'mongodb';
import { cookies } from 'next/headers';
import { verifyAccessToken } from '@/lib/auth';
import { getDeviceStatus } from '@/lib/device-utils';
import { OverviewCards } from '@/components/OverviewCards';
import { FleetMap } from '@/components/FleetMap';

export default async function Overview() {
  const token = cookies().get('access_token')?.value;
  const payload = await verifyAccessToken(token!);
  if (!payload) return null;

  const devices = await db.collection('devices').find({ orgId: payload.orgId }).toArray();
  const onlineCount = devices.filter(d => getDeviceStatus(d.lastSeenAt) === 'online').length;

  // Fetch latest telemetry for initial map state
  const latestTelemetry = await db.collection('telemetry')
    .aggregate([
      { $match: { 'meta.orgId': payload.orgId } },
      { $sort: { timestamp: -1 } },
      { $group: { 
          _id: '$meta.deviceId', 
          lat: { $first: '$lat' }, 
          lng: { $first: '$lng' }, 
          speed: { $first: '$speed' }, 
          heading: { $first: '$heading' },
          ignition: { $first: '$ignition' },
          voltage: { $first: '$voltage' },
          timestamp: { $first: '$timestamp' }
      } }
    ]).toArray();

  const mapDevices = latestTelemetry.map(t => {
    const device = devices.find(d => d._id.toString() === t._id);
    return {
      id: t._id,
      name: device?.name || 'Unknown',
      lat: t.lat,
      lng: t.lng,
      speed: t.speed,
      heading: t.heading,
      ignition: t.ignition,
      voltage: t.voltage,
      lastSeen: t.timestamp,
    };
  });

  const initialStats = {
    onlineCount,
    totalDevices: devices.length,
    avgSpeed: Math.round(latestTelemetry.reduce((acc, curr) => acc + curr.speed, 0) / (latestTelemetry.length || 1)),
    distanceToday: '142 km', // Mocked for now
    openAlerts: 0,
  };

  return (
    <div style={{ height: 'calc(100vh - 64px)', display: 'flex', flexDirection: 'column' }}>
      <OverviewCards initialStats={initialStats} />
      <div style={{ flex: 1, background: '#e4e4e7', borderRadius: 8, overflow: 'hidden' }}>
        <FleetMap initialDevices={mapDevices} />
      </div>
    </div>
  );
}
EOF

echo "▶ 6. Adding MapLibre CSS to Layout..."
cat > apps/web/app/layout.tsx <<'EOF'
import type { ReactNode } from 'react';
import 'maplibre-gl/dist/maplibre-gl.css';
import './globals.css';

export const metadata = {
  title: 'FleetPulse',
  description: 'Real-time IoT fleet dashboard',
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en">
      <body style={{ margin: 0, fontFamily: 'system-ui, sans-serif', background: '#f9f9f9' }}>
        <header style={{ background: '#fff', padding: '16px 32px', borderBottom: '1px solid #ddd' }}>
          <strong>FleetPulse</strong>
        </header>
        <main>{children}</main>
      </body>
    </html>
  );
}
EOF

# Fix the layout padding since the map needs full height
cat > apps/web/app/dashboard/layout.tsx <<'EOF'
import Link from 'next/link';
import { cookies } from 'next/headers';
import { redirect } from 'next/navigation';
import { verifyAccessToken } from '@/lib/auth';

export default async function DashboardLayout({ children }: { children: React.ReactNode }) {
  const token = cookies().get('access_token')?.value;
  const payload = token ? await verifyAccessToken(token) : null;
  if (!payload) redirect('/login');

  const handleLogout = async () => {
    'use server';
    cookies().delete('access_token');
    cookies().delete('refresh_token');
    redirect('/login');
  };

  return (
    <div style={{ display: 'flex', height: 'calc(100vh - 57px)', background: '#f4f4f5' }}>
      <aside style={{ width: 240, background: '#18181b', color: '#fff', padding: 24, display: 'flex', flexDirection: 'column' }}>
        <nav style={{ display: 'flex', flexDirection: 'column', gap: 16, flex: 1 }}>
          <Link href="/dashboard" style={{ color: '#fff', textDecoration: 'none', fontWeight: 'bold' }}>Overview</Link>
          <Link href="/dashboard/devices" style={{ color: '#a1a1aa', textDecoration: 'none' }}>Devices</Link>
        </nav>
        <form action={handleLogout}>
          <button type="submit" style={{ background: 'none', border: 'none', color: '#a1a1aa', cursor: 'pointer', padding: 0 }}>
            Sign out
          </button>
        </form>
      </aside>
      <main style={{ flex: 1, padding: 32, overflowY: 'auto' }}>
        {children}
      </main>
    </div>
  );
}
EOF

echo "▶ 7. Validating types and linting..."
pnpm typecheck
pnpm lint
pnpm format

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Phase 5: MapLibre Live Map, Clustering, Fleet Overview"
fi

echo ""
echo "✅  Phase 5 complete."
echo "To see the live map:"
echo "  1. pnpm dev"
echo "  2. Open http://localhost:3000/dashboard"
echo "  3. Watch the vehicles drive around Kaunas in real-time!"
echo ""