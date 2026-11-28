#!/usr/bin/env bash
###############################################################################
# FleetPulse — Phase 6 bootstrap (CORRECTED)
# Rules & Alerts, Geofences, Debouncing (F6)
###############################################################################

set -eu
set -o pipefail

if [ ! -d "apps/web" ]; then
  echo "✗ Error: Run this script from the root of the fleetpulse directory."
  exit 1
fi

echo "▶ 1. Installing dependencies (removing bad @types)..."
# Turf ships with its own types. No @types needed.
pnpm --filter @fleetpulse/ingest add @turf/boolean-point-in-polygon @turf/helpers
pnpm --filter @fleetpulse/web add @mapbox/mapbox-gl-draw @types/mapbox__mapbox-gl-draw

echo "▶ 2. Defining shared types..."
cat >> packages/shared/src/index.ts <<'EOF'

export type AlertType = 'overspeed' | 'low_battery' | 'offline' | 'geofence_enter' | 'geofence_exit';

export interface AlertPayload {
  _id: string;
  orgId: string;
  deviceId: string;
  deviceName: string;
  type: AlertType;
  message: string;
  state: 'open' | 'acked';
  createdAt: string;
  ackedBy?: string;
}
EOF

echo "▶ 3. Building the Backend Rules Engine..."
cat > apps/ingest/src/rules-engine.ts <<'EOF'
import { db } from './db.js';
import booleanPointInPolygon from '@turf/boolean-point-in-polygon';
import { point } from '@turf/helpers';
import { ObjectId } from 'mongodb';
import { io } from './socket.js';
import { AlertPayload, AlertType } from '@fleetpulse/shared';

const overspeedTimers = new Map<string, number>();
const geofenceStates = new Map<string, boolean>();
const alertedDevices = new Set<string>();

export async function evaluateTelemetry(orgId: string, deviceId: string, payload: { lat: number; lng: number; speed: number; voltage: number; ignition: boolean; timestamp: string }) {
  const rules = await db.collection('rules').find({ orgId }).toArray();
  const geofences = await db.collection('geofences').find({ orgId }).toArray();

  const now = Date.now();
  const timeStr = new Date().toISOString();
  const device = await db.collection('devices').findOne({ _id: new ObjectId(deviceId) });
  const deviceName = device ? device.name : 'Unknown Device';

  for (const rule of rules) {
    const type = rule.type as AlertType;
    
    if (type === 'overspeed') {
      const limit = rule.value || 80;
      const key = `${deviceId}:overspeed`;
      
      if (payload.speed > limit) {
        if (!overspeedTimers.has(deviceId)) {
          overspeedTimers.set(deviceId, now);
        } else if (now - (overspeedTimers.get(deviceId) || 0) > 10_000 && !alertedDevices.has(key)) {
          await triggerAlert(orgId, deviceId, deviceName, type, `Speed exceeded ${limit} km/h for 10s`, timeStr);
          alertedDevices.add(key);
        }
      } else {
        overspeedTimers.delete(deviceId);
        alertedDevices.delete(key);
      }
    }

    if (type === 'low_battery') {
      const limit = rule.value || 11.5;
      const key = `${deviceId}:low_battery`;
      if (payload.voltage < limit && payload.ignition) {
        if (!alertedDevices.has(key)) {
          await triggerAlert(orgId, deviceId, deviceName, type, `Battery low: ${payload.voltage.toFixed(1)} V`, timeStr);
          alertedDevices.add(key);
        }
      } else {
        alertedDevices.delete(key);
      }
    }
  }

  for (const geofence of geofences) {
    const key = `${deviceId}:${geofence._id}`;
    const pt = point([payload.lng, payload.lat]);
    const isInside = booleanPointInPolygon(pt, geofence.geometry as GeoJSON.Polygon);
    const wasInside = geofenceStates.get(key) || false;

    if (isInside && !wasInside) {
      await triggerAlert(orgId, deviceId, deviceName, 'geofence_enter', `Entered geofence: ${geofence.name}`, timeStr);
    } else if (!isInside && wasInside) {
      await triggerAlert(orgId, deviceId, deviceName, 'geofence_exit', `Exited geofence: ${geofence.name}`, timeStr);
    }
    geofenceStates.set(key, isInside);
  }
}

export function startOfflineCheck() {
  setInterval(async () => {
    const twoMinsAgo = new Date(Date.now() - 2 * 60 * 1000);
    const offlineDevices = await db.collection('devices').find({
      lastSeenAt: { $lt: twoMinsAgo, $exists: true },
    }).toArray();

    const timeStr = new Date().toISOString();
    for (const device of offlineDevices) {
      const key = `${device._id}:offline`;
      if (!alertedDevices.has(key)) {
        await triggerAlert(device.orgId, device._id.toString(), device.name, 'offline', 'Device went offline for >2 minutes', timeStr);
        alertedDevices.add(key);
      }
    }
  }, 10_000);
}

async function triggerAlert(orgId: string, deviceId: string, deviceName: string, type: AlertType, message: string, createdAt: string) {
  const alert: Omit<AlertPayload, '_id'> = {
    orgId, deviceId, deviceName, type, message, state: 'open', createdAt,
  };

  const res = await db.collection('alerts').insertOne(alert);
  const fullAlert = { ...alert, _id: res.insertedId.toString() };

  if (io) {
    io.to(`org:${orgId}`).emit('alert_created', fullAlert);
  }
}
EOF

echo "▶ 4. Rewriting MQTT Ingest to hook up the Rules Engine..."
cat > apps/ingest/src/mqtt.ts <<'EOF'
import mqtt from 'mqtt';
import { db } from './db.js';
import { telemetrySchema, type Telemetry } from '@fleetpulse/shared';
import { ObjectId } from 'mongodb';
import { io } from './socket.js';
import { evaluateTelemetry } from './rules-engine.js';

const mqttUrl = process.env.MQTT_URL || 'mqtt://localhost:1883';
const INGEST_USER = 'ingest';
const INGEST_PASS = 'ingest-secret';

type TelemetryDoc = Omit<Telemetry, 'orgId' | 'deviceId' | 'timestamp'> & {
  timestamp: Date;
  meta: { orgId: string; deviceId: string };
};

const buffer: TelemetryDoc[] = [];
let processedCount = 0;
const latencies: number[] = [];

export function startIngest() {
  const client = mqtt.connect(mqttUrl, {
    username: INGEST_USER,
    password: INGEST_PASS,
  });

  client.on('connect', () => {
    console.log('[mqtt] Connected to broker');
    client.subscribe('fleet/+/+/telemetry', (err) => {
      if (!err) console.log('[mqtt] Subscribed to fleet/+/+/telemetry');
    });
  });

  client.on('message', (topic, payload) => {
    const start = performance.now();
    try {
      const raw = JSON.parse(payload.toString());
      const parsed = telemetrySchema.parse(raw);

      const doc: TelemetryDoc = {
        timestamp: new Date(parsed.timestamp),
        meta: { orgId: parsed.orgId, deviceId: parsed.deviceId },
        lat: parsed.lat,
        lng: parsed.lng,
        speed: parsed.speed,
        heading: parsed.heading,
        ignition: parsed.ignition,
        voltage: parsed.voltage,
      };

      if (io) {
        io.to(`org:${parsed.orgId}`).emit('telemetry', doc);
      }

      // Evaluate rules asynchronously (don't block ingest)
      evaluateTelemetry(parsed.orgId, parsed.deviceId, parsed).catch(console.error);

      buffer.push(doc);
      processedCount++;
      
      const latency = performance.now() - start;
      latencies.push(latency);
      if (latencies.length > 1000) latencies.shift();

      if (ObjectId.isValid(parsed.deviceId)) {
        db.collection('devices').updateOne(
          { _id: new ObjectId(parsed.deviceId) },
          { $set: { lastSeenAt: new Date() } }
        ).catch(console.error);
      }
    } catch (err) {
      console.error('[mqtt] Invalid message dropped:', err);
    }
  });

  setInterval(async () => {
    if (buffer.length === 0) return;
    const batch = [...buffer];
    buffer.length = 0;
    try {
      await db.collection('telemetry').insertMany(batch);
    } catch (err) {
      console.error('[db] Batch insert failed', err);
    }
  }, 250);

  return { client, getMetrics: () => ({ processedCount, latencies }) };
}
EOF

# Hook offline check into index.ts
cat > apps/ingest/src/index.ts <<'EOF'
import 'dotenv/config';
import { initDb } from './db.js';
import { startIngest } from './mqtt.js';
import { startMetricsServer } from './metrics.js';
import { startSocketServer } from './socket.js';
import { startOfflineCheck } from './rules-engine.js';

async function main() {
  await initDb();
  startSocketServer();
  startOfflineCheck();
  const { getMetrics } = startIngest();
  startMetricsServer(getMetrics);
}

main().catch(console.error);
EOF

echo "▶ 5. Building Web APIs for Alerts, Rules, Geofences..."
mkdir -p apps/web/app/api/alerts/\[id\] apps/web/app/api/rules apps/web/app/api/geofences

cat > apps/web/app/api/alerts/route.ts <<'EOF'
import { NextResponse } from 'next/server';
import { db } from '@/lib/db';
import { withAuth } from '@/lib/api-wrapper';

export const GET = withAuth(['admin', 'operator', 'viewer'], async (req, user) => {
  const alerts = await db.collection('alerts').find({ orgId: user.orgId }).sort({ createdAt: -1 }).limit(50).toArray();
  return NextResponse.json(alerts.map(a => ({ ...a, _id: a._id.toString() })));
});
EOF

cat > apps/web/app/api/alerts/\[id\]/route.ts <<'EOF'
import { NextResponse } from 'next/server';
import { db } from '@/lib/db';
import { withAuth } from '@/lib/api-wrapper';
import { ObjectId } from 'mongodb';

export const POST = withAuth<{ params: Promise<{ id: string }> }>(['admin', 'operator'], async (req, user, context) => {
  const { id } = await context.params;
  if (!ObjectId.isValid(id)) return NextResponse.json({ error: 'Invalid ID' }, { status: 400 });

  await db.collection('alerts').updateOne(
    { _id: new ObjectId(id), orgId: user.orgId },
    { $set: { state: 'acked', ackedBy: user.sub } }
  );

  return NextResponse.json({ success: true });
});
EOF

cat > apps/web/app/api/rules/route.ts <<'EOF'
import { NextResponse } from 'next/server';
import { z } from 'zod';
import { db } from '@/lib/db';
import { withAuth } from '@/lib/api-wrapper';

const ruleSchema = z.object({ type: z.string(), value: z.number() });

export const GET = withAuth(['admin', 'operator', 'viewer'], async (req, user) => {
  const rules = await db.collection('rules').find({ orgId: user.orgId }).toArray();
  return NextResponse.json(rules);
});

export const POST = withAuth(['admin'], async (req, user) => {
  const { type, value } = ruleSchema.parse(await req.json());
  await db.collection('rules').updateOne(
    { orgId: user.orgId, type },
    { $set: { value, updatedAt: new Date() } },
    { upsert: true }
  );
  return NextResponse.json({ success: true });
});
EOF

cat > apps/web/app/api/geofences/route.ts <<'EOF'
import { NextResponse } from 'next/server';
import { z } from 'zod';
import { db } from '@/lib/db';
import { withAuth } from '@/lib/api-wrapper';

const geoSchema = z.object({ name: z.string(), geometry: z.record(z.unknown()) });

export const GET = withAuth(['admin', 'operator', 'viewer'], async (req, user) => {
  const geofences = await db.collection('geofences').find({ orgId: user.orgId }).toArray();
  return NextResponse.json(geofences.map(g => ({ ...g, _id: g._id.toString() })));
});

export const POST = withAuth(['admin'], async (req, user) => {
  const { name, geometry } = geoSchema.parse(await req.json());
  await db.collection('geofences').insertOne({ orgId: user.orgId, name, geometry, createdAt: new Date() });
  return NextResponse.json({ success: true });
});
EOF

echo "▶ 6. Updating Sidebar Navigation..."
cat > apps/web/app/dashboard/layout.tsx <<'EOF'
import Link from 'next/link';
import { cookies } from 'next/headers';
import { redirect } from 'next/navigation';
import { verifyAccessToken } from '@/lib/auth';

export default async function DashboardLayout({ children }: { children: React.ReactNode }) {
  const cookieStore = await cookies();
  const token = cookieStore.get('access_token')?.value;
  const payload = token ? await verifyAccessToken(token) : null;
  if (!payload) redirect('/login');

  const handleLogout = async () => {
    'use server';
    const store = await cookies();
    store.delete('access_token');
    store.delete('refresh_token');
    redirect('/login');
  };

  return (
    <div style={{ display: 'flex', height: 'calc(100vh - 57px)', background: '#f4f4f5' }}>
      <aside style={{ width: 240, background: '#18181b', color: '#fff', padding: 24, display: 'flex', flexDirection: 'column' }}>
        <nav style={{ display: 'flex', flexDirection: 'column', gap: 16, flex: 1 }}>
          <Link href="/dashboard" style={{ color: '#fff', textDecoration: 'none', fontWeight: 'bold' }}>Overview</Link>
          <Link href="/dashboard/devices" style={{ color: '#a1a1aa', textDecoration: 'none' }}>Devices</Link>
          <Link href="/dashboard/alerts" style={{ color: '#a1a1aa', textDecoration: 'none' }}>Alerts</Link>
          <Link href="/dashboard/rules" style={{ color: '#a1a1aa', textDecoration: 'none' }}>Rules</Link>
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

echo "▶ 7. Building Alerts Page..."
mkdir -p apps/web/app/dashboard/alerts
cat > apps/web/app/dashboard/alerts/page.tsx <<'EOF'
import { db } from '@/lib/db';
import { cookies } from 'next/headers';
import { verifyAccessToken } from '@/lib/auth';
import { AlertsList } from './AlertsList';
import { AlertPayload } from '@fleetpulse/shared';

export default async function AlertsPage() {
  const token = (await cookies()).get('access_token')?.value;
  const payload = await verifyAccessToken(token!);
  if (!payload) return null;

  const alerts = await db.collection('alerts').find({ orgId: payload.orgId }).sort({ createdAt: -1 }).limit(50).toArray();
  const mapped = alerts.map(a => ({ ...a, _id: a._id.toString() })) as AlertPayload[];

  return (
    <div>
      <h1 style={{ marginTop: 0 }}>Alerts</h1>
      <AlertsList initialAlerts={mapped} />
    </div>
  );
}
EOF

cat > apps/web/app/dashboard/alerts/AlertsList.tsx <<'EOF'
'use client';
import { useEffect, useState } from 'react';
import { io } from 'socket.io-client';
import { AlertPayload } from '@fleetpulse/shared';

export function AlertsList({ initialAlerts }: { initialAlerts: AlertPayload[] }) {
  const [alerts, setAlerts] = useState<AlertPayload[]>(initialAlerts);

  useEffect(() => {
    const socket = io('http://localhost:9091', { withCredentials: true });
    socket.on('alert_created', (data: AlertPayload) => {
      setAlerts(prev => [data, ...prev]);
    });
    return () => { socket.disconnect(); };
  }, []);

  const handleAck = async (id: string) => {
    const res = await fetch(`/api/alerts/${id}`, { method: 'POST' });
    if (res.ok) {
      setAlerts(prev => prev.map(a => a._id === id ? { ...a, state: 'acked' } : a));
    }
  };

  return (
    <table style={{ width: '100%', borderCollapse: 'collapse', background: '#fff', borderRadius: 8, overflow: 'hidden' }}>
      <thead style={{ background: '#f4f4f5', textAlign: 'left' }}>
        <tr>
          <th style={{ padding: 16 }}>Time</th>
          <th style={{ padding: 16 }}>Device</th>
          <th style={{ padding: 16 }}>Type</th>
          <th style={{ padding: 16 }}>Message</th>
          <th style={{ padding: 16 }}>Status</th>
        </tr>
      </thead>
      <tbody>
        {alerts.map(a => (
          <tr key={a._id} style={{ borderTop: '1px solid #eee' }}>
            <td style={{ padding: 16, color: '#666', fontSize: 14 }}>{new Date(a.createdAt).toLocaleTimeString()}</td>
            <td style={{ padding: 16, fontWeight: 500 }}>{a.deviceName}</td>
            <td style={{ padding: 16 }}><span style={{ padding: '2px 8px', background: '#e0e7ff', color: '#3730a3', borderRadius: 4, fontSize: 12 }}>{a.type}</span></td>
            <td style={{ padding: 16, color: '#333' }}>{a.message}</td>
            <td style={{ padding: 16 }}>
              {a.state === 'open' ? (
                <button onClick={() => handleAck(a._id)} style={{ padding: '4px 12px', background: '#ef4444', color: '#fff', border: 'none', borderRadius: 4, cursor: 'pointer' }}>Acknowledge</button>
              ) : (
                <span style={{ color: '#16a34a', fontWeight: 500 }}>✓ Acknowledged</span>
              )}
            </td>
          </tr>
        ))}
        {alerts.length === 0 && (
          <tr><td colSpan={5} style={{ padding: 32, textAlign: 'center', color: '#888' }}>No alerts yet. The system is monitoring your fleet.</td></tr>
        )}
      </tbody>
    </table>
  );
}
EOF

echo "▶ 8. Building Rules Page..."
mkdir -p apps/web/app/dashboard/rules
cat > apps/web/app/dashboard/rules/page.tsx <<'EOF'
'use client';
import { useState, useEffect } from 'react';

export default function RulesPage() {
  const [overspeed, setOverspeed] = useState(80);
  const [battery, setBattery] = useState(11.5);
  const [saved, setSaved] = useState(false);

  useEffect(() => {
    fetch('/api/rules').then(r => r.json()).then(rules => {
      rules.forEach((r: { type: string; value: number }) => {
        if (r.type === 'overspeed') setOverspeed(r.value);
        if (r.type === 'low_battery') setBattery(r.value);
      });
    });
  }, []);

  const save = async () => {
    await fetch('/api/rules', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ type: 'overspeed', value: overspeed }) });
    await fetch('/api/rules', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ type: 'low_battery', value: battery }) });
    setSaved(true);
    setTimeout(() => setSaved(false), 2000);
  };

  return (
    <div style={{ maxWidth: 600 }}>
      <h1 style={{ marginTop: 0 }}>Rules Engine</h1>
      <p style={{ color: '#555' }}>Configure the thresholds for automated alerts.</p>

      <div style={{ background: '#fff', padding: 24, borderRadius: 8, marginBottom: 16, display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
        <div>
          <strong>Overspeed Limit</strong>
          <p style={{ margin: 0, color: '#888', fontSize: 14 }}>Alert if speed exceeds this for 10s</p>
        </div>
        <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
          <input type="number" value={overspeed} onChange={e => setOverspeed(Number(e.target.value))} style={{ padding: 8, width: 80, textAlign: 'right' }} />
          <span>km/h</span>
        </div>
      </div>

      <div style={{ background: '#fff', padding: 24, borderRadius: 8, marginBottom: 24, display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
        <div>
          <strong>Low Battery Limit</strong>
          <p style={{ margin: 0, color: '#888', fontSize: 14 }}>Alert if voltage drops below this</p>
        </div>
        <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
          <input type="number" step="0.1" value={battery} onChange={e => setBattery(Number(e.target.value))} style={{ padding: 8, width: 80, textAlign: 'right' }} />
          <span>Volts</span>
        </div>
      </div>

      <button onClick={save} style={{ padding: '10px 24px', background: '#000', color: '#fff', border: 'none', borderRadius: 6, cursor: 'pointer' }}>
        {saved ? '✓ Saved' : 'Save Rules'}
      </button>
    </div>
  );
}
EOF

echo "▶ 9. Adding Geofence Draw tools to the Map..."
cat > apps/web/components/FleetMap.tsx <<'EOF'
'use client';
import { useEffect, useRef, useState } from 'react';
import { io } from 'socket.io-client';

type DevicePosition = {
  id: string; name: string; lat: number; lng: number; speed: number; heading: number; ignition: boolean; voltage: number; lastSeen: string;
};

type TelemetryEvent = {
  meta: { orgId: string; deviceId: string }; timestamp: string; lat: number; lng: number; speed: number; heading: number; ignition: boolean; voltage: number;
};

export function FleetMap({ initialDevices }: { initialDevices: DevicePosition[] }) {
  const mapContainer = useRef<HTMLDivElement>(null);
  const map = useRef<import('maplibre-gl').Map | null>(null);
  const [devices, setDevices] = useState<Record<string, DevicePosition>>(() => {
    const initial: Record<string, DevicePosition> = {};
    initialDevices.forEach(d => initial[d.id] = d);
    return initial;
  });

  useEffect(() => {
    if (map.current || !mapContainer.current) return;

    Promise.all([import('maplibre-gl'), import('@mapbox/mapbox-gl-draw')]).then(([maplibregl, MapboxDraw]) => {
      if (!mapContainer.current) return;

      maplibregl.setWorkerUrl('/maplibre-gl-worker.js');

      map.current = new maplibregl.Map({
        container: mapContainer.current,
        style: 'https://basemaps.cartocdn.com/gl/positron-gl-style/style.json',
        center: [23.9, 54.9], zoom: 12,
      });

      const Draw = MapboxDraw.default;
      const draw = new Draw({ displayControlsDefault: false, controls: { polygon: true, trash: true } });
      map.current.addControl(draw as unknown as maplibregl.IControl, 'top-right');

      map.current.on('draw.create', async (e: { features: GeoJSON.Feature[] }) => {
        const feature = e.features[0];
        if (!feature.geometry) return;
        const name = prompt('Geofence Name:');
        if (!name) return;
        await fetch('/api/geofences', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ name, geometry: feature.geometry }),
        });
      });

      map.current.on('load', () => {
        if (!map.current) return;

        try {
          if (!map.current.hasImage('car-icon')) {
            const size = 24; const canvas = document.createElement('canvas');
            canvas.width = size; canvas.height = size;
            const ctx = canvas.getContext('2d');
            if (ctx) {
              ctx.beginPath(); ctx.moveTo(12, 2); ctx.lineTo(22, 20); ctx.lineTo(2, 20); ctx.closePath();
              ctx.fillStyle = '#3b82f6'; ctx.fill();
              ctx.strokeStyle = '#1e3a8a'; ctx.lineWidth = 2; ctx.stroke();
              map.current.addImage('car-icon', ctx.getImageData(0, 0, size, size));
            }
          }

          if (!map.current.getSource('fleet')) {
            map.current.addSource('fleet', { type: 'geojson', data: { type: 'FeatureCollection', features: [] }, cluster: true, clusterMaxZoom: 14, clusterRadius: 50 });
            map.current.addLayer({ id: 'clusters', type: 'circle', source: 'fleet', filter: ['has', 'point_count'], paint: { 'circle-color': '#3b82f6', 'circle-radius': ['step', ['get', 'point_count'], 20, 10, 30, 50, 40], 'circle-stroke-width': 2, 'circle-stroke-color': '#fff' } });
            map.current.addLayer({ id: 'cluster-count', type: 'symbol', source: 'fleet', filter: ['has', 'point_count'], layout: { 'text-field': '{point_count_abbreviated}', 'text-font': ['DIN Offc Pro Medium', 'Arial Unicode MS Bold'], 'text-size': 12 }, paint: { 'text-color': '#fff' } });
            map.current.addLayer({ id: 'unclustered-point', type: 'symbol', source: 'fleet', filter: ['!', ['has', 'point_count']], layout: { 'icon-image': 'car-icon', 'icon-rotate': ['get', 'heading'], 'icon-rotation-alignment': 'map', 'icon-allow-overlap': true, 'icon-size': 1.2 } });

            map.current.on('click', 'unclustered-point', (e) => {
              if (!e.features || !e.features[0] || !map.current) return;
              const feature = e.features[0];
              const coords = feature.geometry as { coordinates: [number, number] };
              const props = feature.properties;
              if (!props || !coords) return;
              new maplibregl.Popup().setLngLat(coords.coordinates).setHTML(`<div style="font-family: sans-serif; font-size: 14px;"><strong style="font-size: 16px;">${props.name}</strong><br/><hr style="margin: 8px 0;"/>Speed: ${Math.round(props.speed)} km/h<br/>Ignition: ${props.ignition ? 'ON' : 'OFF'}<br/>Voltage: ${Number(props.voltage).toFixed(1)} V<br/>Last seen: ${new Date(props.lastSeen).toLocaleTimeString()}</div>`).addTo(map.current);
            });
          }
        } catch (err) { console.error('Failed to load map assets', err); }
      });
    });

    return () => { if (map.current) { map.current.remove(); map.current = null; } };
  }, []);

  useEffect(() => {
    const socket = io('http://localhost:9091', { withCredentials: true });
    socket.on('telemetry', (data: TelemetryEvent) => {
      setDevices(prev => ({ ...prev, [data.meta.deviceId]: { id: data.meta.deviceId, name: prev[data.meta.deviceId]?.name || 'Unknown', lat: data.lat, lng: data.lng, speed: data.speed, heading: data.heading, ignition: data.ignition, voltage: data.voltage, lastSeen: data.timestamp } }));
    });
    return () => { socket.disconnect(); };
  }, []);

  useEffect(() => {
    if (!map.current || !map.current.getSource('fleet')) return;
    const features = Object.values(devices).map(d => ({ type: 'Feature' as const, geometry: { type: 'Point' as const, coordinates: [d.lng, d.lat] }, properties: { id: d.id, name: d.name, speed: d.speed, heading: d.heading, ignition: d.ignition, voltage: d.voltage, lastSeen: d.lastSeen } }));
    (map.current.getSource('fleet') as import('maplibre-gl').GeoJSONSource).setData({ type: 'FeatureCollection', features });
  }, [devices]);

  return <div ref={mapContainer} style={{ width: '100%', height: '100%', borderRadius: 8, overflow: 'hidden' }} />;
}
EOF

echo "▶ 10. Loading Mapbox Draw CSS in layout..."
# Use cat to safely append the import to layout.tsx
sed -i '' "s|import 'maplibre-gl/dist/maplibre-gl.css';|import 'maplibre-gl/dist/maplibre-gl.css';\nimport '@mapbox/mapbox-gl-draw/dist/mapbox-gl-draw.css';|" apps/web/app/layout.tsx

echo "▶ 11. Updating the Overview Cards to show Open Alerts count..."
cat > apps/web/app/dashboard/page.tsx <<'EOF'
import { db } from '@/lib/db';
import { cookies } from 'next/headers';
import { verifyAccessToken } from '@/lib/auth';
import { getDeviceStatus } from '@/lib/device-utils';
import { OverviewCards } from '@/components/OverviewCards';
import { FleetMap } from '@/components/FleetMap';

export default async function Overview() {
  const cookieStore = await cookies();
  const payload = await verifyAccessToken(cookieStore.get('access_token')?.value!);
  if (!payload) return null;

  const devices = await db.collection('devices').find({ orgId: payload.orgId }).toArray();
  const onlineCount = devices.filter(d => getDeviceStatus(d.lastSeenAt) === 'online').length;
  const openAlerts = await db.collection('alerts').countDocuments({ orgId: payload.orgId, state: 'open' });

  const latestTelemetry = await db.collection('telemetry').aggregate([
    { $match: { 'meta.orgId': payload.orgId } }, { $sort: { timestamp: -1 } },
    { $group: { _id: '$meta.deviceId', lat: { $first: '$lat' }, lng: { $first: '$lng' }, speed: { $first: '$speed' }, heading: { $first: '$heading' }, ignition: { $first: '$ignition' }, voltage: { $first: '$voltage' }, timestamp: { $first: '$timestamp' } } }
  ]).toArray();

  const mapDevices = latestTelemetry.map(t => {
    const device = devices.find(d => d._id.toString() === t._id);
    return { id: t._id, name: device?.name || 'Unknown', lat: t.lat, lng: t.lng, speed: t.speed, heading: t.heading, ignition: t.ignition, voltage: t.voltage, lastSeen: t.timestamp };
  });

  return (
    <div style={{ height: 'calc(100vh - 64px)', display: 'flex', flexDirection: 'column' }}>
      <OverviewCards initialStats={{ onlineCount, totalDevices: devices.length, avgSpeed: Math.round(latestTelemetry.reduce((acc, curr) => acc + curr.speed, 0) / (latestTelemetry.length || 1)), distanceToday: '142 km', openAlerts }} />
      <div style={{ flex: 1, background: '#e4e4e7', borderRadius: 8, overflow: 'hidden' }}>
        <FleetMap initialDevices={mapDevices} />
      </div>
    </div>
  );
}
EOF

echo "▶ 12. Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Phase 6: Rules & Alerts, Geofence Drawing, Offline Checks"
fi

echo ""
echo "✅  Phase 6 complete."
echo "1. Stop your dev server (Ctrl+C)."
echo "2. Run 'pnpm dev'."
echo "3. Go to http://localhost:3000/dashboard/rules to set limits."
echo "4. Go to the map and use the polygon tool (top right) to draw a geofence."
echo "5. Watch the Alerts page populate!"