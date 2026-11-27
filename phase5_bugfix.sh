#!/usr/bin/env bash
set -eu

echo "▶ 1. Fixing Simulator coordinates (moving cars to Kaunas)..."
sed -i '' "s/let lng = 25.2797 + (Math.random() - 0.5) \* 0.05;/let lng = 23.9 + (Math.random() - 0.5) * 0.05;/" apps/simulator/src/index.ts

echo "▶ 2. Adding HTTP broadcast endpoint to Ingest Socket server..."
cat > apps/ingest/src/socket.ts <<'EOF'
import { Server } from 'socket.io';
import { createServer } from 'http';
import { jwtVerify } from 'jose';

const accessSecret = new TextEncoder().encode(process.env.JWT_SECRET || 'fallback-secret');

export let io: Server;

export function startSocketServer() {
  const httpServer = createServer((req, res) => {
    // Internal endpoint for Next.js API routes to trigger broadcasts
    if (req.method === 'POST' && req.url === '/api/broadcast') {
      let body = '';
      req.on('data', chunk => { body += chunk.toString(); });
      req.on('end', () => {
        try {
          const { room, event, payload } = JSON.parse(body);
          if (io && room && event) {
            io.to(room).emit(event, payload);
            res.writeHead(200).end('OK');
            return;
          }
        } catch (e) {
          console.error('Broadcast error', e);
        }
        res.writeHead(400).end('Bad Request');
      });
    } else {
      res.writeHead(404).end();
    }
  });
  
  io = new Server(httpServer, {
    cors: {
      origin: 'http://localhost:3000',
      credentials: true,
    },
  });

  io.use(async (socket, next) => {
    try {
      const rawCookies = socket.handshake.headers.cookie || '';
      const tokenMatch = rawCookies.match(/(?:^|;\s*)access_token=([^;]*)/);
      const token = tokenMatch ? tokenMatch[1] : null;

      if (!token) return next(new Error('Unauthorized: No token'));

      const { payload } = await jwtVerify(token, accessSecret);
      socket.data.user = payload;
      next();
    } catch {
      next(new Error('Unauthorized: Invalid token'));
    }
  });

  io.on('connection', (socket) => {
    const user = socket.data.user;
    const room = `org:${user.orgId}`;
    
    socket.join(room);
    console.log(`[socket] Client connected to ${room} (User: ${user.sub})`);

    socket.on('disconnect', () => {
      console.log(`[socket] Client disconnected from ${room}`);
    });
  });

  httpServer.listen(9091, () => {
    console.log('[socket] Gateway running on http://localhost:9091');
  });
}
EOF

echo "▶ 3. Telling Next.js to broadcast when a device is created..."
cat > apps/web/app/api/devices/route.ts <<'EOF'
import { NextResponse } from 'next/server';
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

export const GET = withAuth(['admin', 'operator', 'viewer'], async (req, user) => {
  const devices = await db.collection('devices').find({ orgId: user.orgId }).toArray();
  const parsed = devices.map(d => ({
    ...d,
    _id: d._id.toString(),
    status: getDeviceStatus(d.lastSeenAt),
  }));
  return NextResponse.json(parsed);
});

export const POST = withAuth(['admin'], async (req, user) => {
  try {
    const body = await req.json();
    const { name, imeiLikeId } = createDeviceSchema.parse(body);

    const deviceId = new ObjectId();
    const mqttUsername = `dev_${deviceId.toString().slice(-6)}`;
    const mqttPassword = crypto.randomBytes(8).toString('hex');

    const newDevice = {
      _id: deviceId,
      orgId: user.orgId,
      name,
      imeiLikeId,
      mqttUsername,
      mqttPassword,
      lastSeenAt: null,
      createdAt: new Date(),
    };

    await db.collection('devices').insertOne(newDevice);
    addDeviceToMqtt(mqttUsername, mqttPassword, user.orgId, deviceId.toString());

    // Broadcast to other browser windows
    fetch('http://localhost:9091/api/broadcast', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        room: `org:${user.orgId}`,
        event: 'device_created',
        payload: { ...newDevice, _id: deviceId.toString(), status: 'offline' }
      })
    }).catch(console.error);

    return NextResponse.json({
      success: true,
      device: { id: deviceId.toString(), name, imeiLikeId, mqttUsername, mqttPassword }
    });
  } catch {
    return NextResponse.json({ error: 'Invalid payload or duplicate IMEI' }, { status: 400 });
  }
});
EOF

echo "▶ 4. Listening for device_created in the UI..."
cat > apps/web/app/dashboard/devices/DeviceList.tsx <<'EOF'
'use client';
import { useState, useEffect } from 'react';
import { io } from 'socket.io-client';

type Device = { id: string; name: string; imeiLikeId: string; status: string; lastSeenAt: Date | null };

type TelemetryEvent = {
  meta: { orgId: string; deviceId: string };
  timestamp: string;
  lat: number;
  lng: number;
  speed: number;
};

export function DeviceList({ initialDevices }: { initialDevices: Device[] }) {
  const [devices, setDevices] = useState<Device[]>(initialDevices);
  const [showAdd, setShowAdd] = useState(false);
  const [form, setForm] = useState({ name: '', imeiLikeId: '' });
  const [creds, setCreds] = useState<{ mqttUsername: string; mqttPassword: string } | null>(null);

  useEffect(() => {
    const socket = io('http://localhost:9091', { withCredentials: true });

    socket.on('telemetry', (data: TelemetryEvent) => {
      setDevices(prev => prev.map(d => {
        if (d.id === data.meta.deviceId) return { ...d, status: 'online', lastSeenAt: new Date() };
        return d;
      }));
    });

    // Listen for new devices created by other users/tabs
    socket.on('device_created', (data: any) => {
      setDevices(prev => {
        // Prevent duplicates if we created it ourselves
        if (prev.some(d => d.id === data._id)) return prev;
        return [...prev, { id: data._id, name: data.name, imeiLikeId: data.imeiLikeId, status: 'offline', lastSeenAt: null }];
      });
    });

    return () => { socket.disconnect(); };
  }, []);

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

echo "▶ Validating types and linting..."
pnpm typecheck
pnpm lint

if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Fix: Align simulator coordinates to Kaunas, add realtime device broadcast"
fi

echo ""
echo "✅  Phase 5 Bugfixes complete."
echo "1. Stop your dev server (Ctrl+C)."
echo "2. Run 'pnpm dev' to restart everything (the simulator will now see your existing devices!)."
echo "3. Refresh the dashboard."