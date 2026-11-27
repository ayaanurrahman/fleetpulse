#!/usr/bin/env bash
###############################################################################
# FleetPulse — Phase 2 bootstrap
# Device Management, MQTT Credentials, Online/Offline Status (F2)
###############################################################################

set -eu
set -o pipefail

if [ ! -d "apps/web" ]; then
  echo "✗ Error: Run this script from the root of the fleetpulse directory."
  exit 1
fi

echo "▶ 1. Configuring Mosquitto for Dynamic Auth..."
mkdir -p docker/mosquitto/config
touch docker/mosquitto/config/passwd
touch docker/mosquitto/config/acl

# Update docker-compose.yml to mount the config directory
cat > docker-compose.yml <<'EOF'
services:
  mongo:
    image: mongo:7
    container_name: fleetpulse-mongo
    ports: ["27017:27017"]
    volumes: ["mongo-data:/data/db"]
    healthcheck:
      test: ["CMD", "mongosh", "--quiet", "--eval", "db.runCommand({ ping: 1 }).ok"]
      interval: 5s
      timeout: 3s
      retries: 20

  mosquitto:
    image: eclipse-mosquitto:2
    container_name: fleetpulse-mosquitto
    ports: ["1883:1883"]
    volumes:
      - ./docker/mosquitto/config:/mosquitto/config

  mongo-express:
    image: mongo-express:1.0.2-20
    container_name: fleetpulse-mongo-express
    ports: ["8081:8081"]
    environment:
      ME_CONFIG_MONGODB_URL: mongodb://mongo:27017/
      ME_CONFIG_BASICAUTH: "false"
    depends_on:
      mongo:
        condition: service_healthy

volumes:
  mongo-data:
EOF

# Update mosquitto.conf to enforce auth
cat > docker/mosquitto/config/mosquitto.conf <<'EOF'
listener 1883
allow_anonymous false
password_file /mosquitto/config/passwd
acl_file /mosquitto/config/acl
persistence false
log_dest stdout
EOF

echo "▶ 2. Creating MQTT Sync Utility..."
mkdir -p apps/web/lib
cat > apps/web/lib/mqtt-sync.ts <<'EOF'
import { execSync } from 'child_process';
import fs from 'fs';
import path from 'path';

const configDir = path.join(process.cwd(), '../../docker/mosquitto/config');
const passwdFile = path.join(configDir, 'passwd');
const aclFile = path.join(configDir, 'acl');

export function addDeviceToMqtt(username: string, password: string, orgId: string, deviceId: string) {
  // 1. Generate hash and append to passwd file using the mosquitto container
  // Note: We use docker exec so the hash format perfectly matches Mosquitto's expectations
  try {
    execSync(`docker exec fleetpulse-mosquitto mosquitto_passwd -b /mosquitto/config/passwd ${username} ${password}`);
  } catch (e) {
    console.error('Failed to update mosquitto passwd', e);
  }

  // 2. Append ACL rule
  const aclRule = `\nuser ${username}\ntopic write fleet/${orgId}/${deviceId}/telemetry\n`;
  fs.appendFileSync(aclFile, aclRule);

  // 3. Reload Mosquitto to pick up new files
  try {
    execSync('docker exec fleetpulse-mosquitto kill -HUP 1 || docker restart fleetpulse-mosquitto');
  } catch (e) {
    console.error('Failed to reload mosquitto', e);
  }
}
EOF

echo "▶ 3. Creating Device Status Utility..."
cat > apps/web/lib/device-utils.ts <<'EOF'
export function getDeviceStatus(lastSeenAt: string | Date | null | undefined): 'online' | 'offline' {
  if (!lastSeenAt) return 'offline';
  const lastSeen = new Date(lastSeenAt).getTime();
  const now = Date.now();
  // Online if seen in the last 60 seconds
  return (now - lastSeen) <= 60_000 ? 'online' : 'offline';
}
EOF

echo "▶ 4. Creating Device APIs..."
mkdir -p apps/web/app/api/devices/\[id\]

# GET /api/devices & POST /api/devices
cat > apps/web/app/api/devices/route.ts <<'EOF'
import { NextRequest, NextResponse } from 'next/server';
import { z } from 'zod';
import { db } from '@/lib/db';
import { withAuth } from '@/lib/api-wrapper';
import { ObjectId } from 'mongodb';
import crypto from 'crypto';
import { addDeviceToMqtt } from '@/lib/mqtt-sync';
import { getDeviceStatus } from '@/lib/device-utils';

const createDeviceSchema = z.object({
  name: z.string().min(2),
  imeiLikeId: z.string().min(5),
});

// List devices
export const GET = withAuth(['admin', 'operator', 'viewer'], async (req, user) => {
  const devices = await db.collection('devices').find({ orgId: user.orgId }).toArray();
  const parsed = devices.map(d => ({
    ...d,
    _id: d._id.toString(),
    status: getDeviceStatus(d.lastSeenAt),
  }));
  return NextResponse.json(parsed);
});

// Create device
export const POST = withAuth(['admin'], async (req, user) => {
  try {
    const body = await req.json();
    const { name, imeiLikeId } = createDeviceSchema.parse(body);

    const deviceId = new ObjectId();
    const mqttUsername = `dev_${deviceId.toString().slice(-6)}`;
    const mqttPassword = crypto.randomBytes(8).toString('hex');

    await db.collection('devices').insertOne({
      _id: deviceId,
      orgId: user.orgId,
      name,
      imeiLikeId,
      mqttUsername,
      mqttPassword,
      lastSeenAt: null,
      createdAt: new Date(),
    });

    // Register with Mosquitto
    addDeviceToMqtt(mqttUsername, mqttPassword, user.orgId, deviceId.toString());

    return NextResponse.json({
      success: true,
      device: { id: deviceId.toString(), name, imeiLikeId, mqttUsername, mqttPassword }
    });
  } catch {
    return NextResponse.json({ error: 'Invalid payload or duplicate IMEI' }, { status: 400 });
  }
});
EOF

# DELETE /api/devices/[id]
cat > apps/web/app/api/devices/\[id\]/route.ts <<'EOF'
import { NextResponse } from 'next/server';
import { db } from '@/lib/db';
import { withAuth } from '@/lib/api-wrapper';
import { ObjectId } from 'mongodb';

export const DELETE = withAuth(['admin'], async (req, user, context: { params: { id: string } }) => {
  const { id } = context.params;
  if (!id || !ObjectId.isValid(id)) {
    return NextResponse.json({ error: 'Invalid ID' }, { status: 400 });
  }

  const result = await db.collection('devices').deleteOne({
    _id: new ObjectId(id),
    orgId: user.orgId,
  });

  if (result.deletedCount === 0) {
    return NextResponse.json({ error: 'Device not found' }, { status: 404 });
  }

  return NextResponse.json({ success: true });
});
EOF

echo "▶ 5. Creating Dashboard Layout and Device UI..."
mkdir -p apps/web/app/dashboard/devices

# Add basic navigation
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
    <div style={{ display: 'flex', minHeight: '100vh', background: '#f4f4f5' }}>
      <aside style={{ width: 240, background: '#18181b', color: '#fff', padding: 24 }}>
        <h2 style={{ marginBottom: 32, fontSize: 20 }}>FleetPulse</h2>
        <nav style={{ display: 'flex', flexDirection: 'column', gap: 16 }}>
          <Link href="/dashboard" style={{ color: '#a1a1aa', textDecoration: 'none' }}>Overview</Link>
          <Link href="/dashboard/devices" style={{ color: '#fff', textDecoration: 'none', fontWeight: 'bold' }}>Devices</Link>
        </nav>
        <form action={handleLogout} style={{ marginTop: 'auto', position: 'absolute', bottom: 24 }}>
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

# Update Overview page to remove duplicate layout
cat > apps/web/app/dashboard/page.tsx <<'EOF'
import { db } from '@/lib/db';
import { ObjectId } from 'mongodb';
import { cookies } from 'next/headers';
import { verifyAccessToken } from '@/lib/auth';

export default async function Overview() {
  const token = cookies().get('access_token')?.value;
  const payload = await verifyAccessToken(token!);
  
  const org = await db.collection('orgs').findOne({ _id: new ObjectId(payload!.orgId) });

  return (
    <div>
      <h1 style={{ marginTop: 0 }}>Overview</h1>
      <p style={{ color: '#555' }}>Welcome to {org?.name}.</p>
      <div style={{ marginTop: 32, display: 'flex', gap: 16 }}>
        <div style={{ padding: 24, background: '#fff', borderRadius: 8, flex: 1 }}>
          <h3 style={{ margin: 0, color: '#888', fontSize: 14, textTransform: 'uppercase' }}>Next step</h3>
          <p style={{ margin: '8px 0 0 0', fontSize: 18 }}>Add your first device</p>
        </div>
      </div>
    </div>
  );
}
EOF

# Devices Page (Server Component)
cat > apps/web/app/dashboard/devices/page.tsx <<'EOF'
import { db } from '@/lib/db';
import { getDeviceStatus } from '@/lib/device-utils';
import { DeviceList } from './DeviceList';

export default async function DevicesPage() {
  const devices = await db.collection('devices').find().toArray();
  const mapped = devices.map(d => ({
    id: d._id.toString(),
    name: d.name,
    imeiLikeId: d.imeiLikeId,
    status: getDeviceStatus(d.lastSeenAt),
    lastSeenAt: d.lastSeenAt,
  }));

  return (
    <div>
      <h1 style={{ marginTop: 0 }}>Devices</h1>
      <DeviceList initialDevices={mapped} />
    </div>
  );
}
EOF

# Devices Page (Client Component for state/interactivity)
cat > apps/web/app/dashboard/devices/DeviceList.tsx <<'EOF'
'use client';
import { useState } from 'react';

type Device = { id: string; name: string; imeiLikeId: string; status: string; lastSeenAt: Date | null };

export function DeviceList({ initialDevices }: { initialDevices: Device[] }) {
  const [devices, setDevices] = useState<Device[]>(initialDevices);
  const [showAdd, setShowAdd] = useState(false);
  const [form, setForm] = useState({ name: '', imeiLikeId: '' });
  const [creds, setCreds] = useState<{ mqttUsername: string; mqttPassword: string } | null>(null);

  const handleAdd = async (e: React.FormEvent) => {
    e.preventDefault();
    const res = await fetch('/api/devices', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(form),
    });
    if (res.ok) {
      const data = await res.json();
      setCreds({ mqttUsername: data.device.mqttUsername, mqttPassword: data.device.mqttPassword });
      setDevices([...devices, { ...data.device, status: 'offline', lastSeenAt: null }]);
      setShowAdd(false);
      setForm({ name: '', imeiLikeId: '' });
    } else {
      alert('Failed to add device');
    }
  };

  const handleDelete = async (id: string) => {
    if (!confirm('Delete this device?')) return;
    const res = await fetch(`/api/devices/${id}`, { method: 'DELETE' });
    if (res.ok) setDevices(devices.filter(d => d.id !== id));
  };

  return (
    <div>
      <button onClick={() => setShowAdd(true)} style={{ padding: '8px 16px', background: '#000', color: '#fff', border: 'none', borderRadius: 6, marginBottom: 24 }}>
        + Add Device
      </button>

      <table style={{ width: '100%', borderCollapse: 'collapse', background: '#fff', borderRadius: 8, overflow: 'hidden' }}>
        <thead style={{ background: '#f4f4f5', textAlign: 'left' }}>
          <tr>
            <th style={{ padding: 16 }}>Status</th>
            <th style={{ padding: 16 }}>Name</th>
            <th style={{ padding: 16 }}>IMEI / ID</th>
            <th style={{ padding: 16 }}>Actions</th>
          </tr>
        </thead>
        <tbody>
          {devices.map(d => (
            <tr key={d.id} style={{ borderTop: '1px solid #eee' }}>
              <td style={{ padding: 16 }}>
                <span style={{ display: 'inline-block', width: 8, height: 8, borderRadius: 4, background: d.status === 'online' ? '#22c55e' : '#ef4444', marginRight: 8 }}></span>
                {d.status}
              </td>
              <td style={{ padding: 16, fontWeight: 500 }}>{d.name}</td>
              <td style={{ padding: 16, color: '#666' }}>{d.imeiLikeId}</td>
              <td style={{ padding: 16 }}>
                <button onClick={() => handleDelete(d.id)} style={{ color: 'red', background: 'none', border: 'none', cursor: 'pointer' }}>Delete</button>
              </td>
            </tr>
          ))}
          {devices.length === 0 && (
            <tr><td colSpan={4} style={{ padding: 32, textAlign: 'center', color: '#888' }}>No devices found. Add one above.</td></tr>
          )}
        </tbody>
      </table>

      {showAdd && (
        <div style={{ position: 'fixed', inset: 0, background: 'rgba(0,0,0,0.5)', display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
          <form onSubmit={handleAdd} style={{ background: '#fff', padding: 32, borderRadius: 8, width: 400 }}>
            <h2 style={{ marginTop: 0 }}>Add Device</h2>
            <input required placeholder="Device Name (e.g. Truck 1)" value={form.name} onChange={e => setForm({...form, name: e.target.value})} style={{ width: '100%', padding: 8, marginBottom: 12, boxSizing: 'border-box' }} />
            <input required placeholder="IMEI (e.g. 123456789)" value={form.imeiLikeId} onChange={e => setForm({...form, imeiLikeId: e.target.value})} style={{ width: '100%', padding: 8, marginBottom: 24, boxSizing: 'border-box' }} />
            <div style={{ display: 'flex', gap: 12, justifyContent: 'flex-end' }}>
              <button type="button" onClick={() => setShowAdd(false)} style={{ padding: '8px 16px', background: 'none', border: '1px solid #ccc', borderRadius: 6 }}>Cancel</button>
              <button type="submit" style={{ padding: '8px 16px', background: '#000', color: '#fff', border: 'none', borderRadius: 6 }}>Create</button>
            </div>
          </form>
        </div>
      )}

      {creds && (
        <div style={{ position: 'fixed', inset: 0, background: 'rgba(0,0,0,0.5)', display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
          <div style={{ background: '#fff', padding: 32, borderRadius: 8, width: 400 }}>
            <h2 style={{ marginTop: 0, color: '#16a34a' }}>Device Created!</h2>
            <p style={{ fontSize: 14, color: '#555' }}>Save these MQTT credentials securely. The password will not be shown again.</p>
            <div style={{ background: '#f4f4f5', padding: 16, borderRadius: 6, fontFamily: 'monospace', fontSize: 14 }}>
              <div><strong>User:</strong> {creds.mqttUsername}</div>
              <div><strong>Pass:</strong> {creds.mqttPassword}</div>
            </div>
            <button onClick={() => setCreds(null)} style={{ width: '100%', padding: 10, marginTop: 24, background: '#000', color: '#fff', border: 'none', borderRadius: 6 }}>I've saved them</button>
          </div>
        </div>
      )}
    </div>
  );
}
EOF

echo "▶ 6. Adding Unit Tests for Status Logic..."
cat > apps/web/lib/device-utils.test.ts <<'EOF'
import { describe, it, expect } from 'vitest';
import { getDeviceStatus } from './device-utils';

describe('getDeviceStatus', () => {
  it('returns offline if lastSeenAt is null', () => {
    expect(getDeviceStatus(null)).toBe('offline');
  });
  it('returns online if seen within 60s', () => {
    expect(getDeviceStatus(new Date())).toBe('online');
    expect(getDeviceStatus(new Date(Date.now() - 30_000))).toBe('online');
  });
  it('returns offline if seen > 60s ago', () => {
    expect(getDeviceStatus(new Date(Date.now() - 61_000))).toBe('offline');
  });
});
EOF

echo "▶ 7. Updating Playwright Test for Device Creation..."
cat > e2e/devices.spec.ts <<'EOF'
import { test, expect } from '@playwright/test';

test('Can create and list a device', async ({ page }) => {
  // 1. Log in
  await page.goto('/login');
  await page.getByRole('button', { name: 'Try Demo' }).click();
  await page.waitForURL('**/dashboard');

  // 2. Go to devices
  await page.getByRole('link', { name: 'Devices' }).click();
  await expect(page.getByRole('heading', { name: 'Devices' })).toBeVisible();

  // 3. Add device
  await page.getByRole('button', { name: '+ Add Device' }).click();
  await page.getByPlaceholder('Device Name (e.g. Truck 1)').fill('Playwright Truck');
  await page.getByPlaceholder('IMEI (e.g. 123456789)').fill('999888777');
  await page.getByRole('button', { name: 'Create' }).click();

  // 4. Verify credentials modal appears
  await expect(page.getByText('Device Created!')).toBeVisible();
  await page.getByRole('button', { name: "I've saved them" }).click();

  // 5. Verify device is in table
  await expect(page.getByRole('cell', { name: 'Playwright Truck' })).toBeVisible();
  await expect(page.getByRole('cell', { name: '999888777' })).toBeVisible();
});
EOF

echo "▶ 8. Running Docker Compose down/up to apply Mosquitto changes..."
docker compose down
docker compose up -d
echo "   Waiting for MongoDB to be healthy..."
sleep 4

echo "▶ 9. Validating types and linting..."
pnpm typecheck
pnpm lint
pnpm format

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Phase 2: Device Management, Mosquitto Auth, Online Status"
fi

echo ""
echo "✅  Phase 2 complete."
echo "To test the UI:"
echo "  1. pnpm dev"
echo "  2. Open http://localhost:3000/dashboard/devices"
echo "  3. Click '+ Add Device' to generate MQTT credentials"
echo ""