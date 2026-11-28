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
      if (!data || !data.meta || !data.meta.deviceId) return;
      setDevices(prev => prev.map(d => {
        if (d.id === data.meta.deviceId) return { ...d, status: 'online', lastSeenAt: new Date() };
        return d;
      }));
    });

    // Listen for new devices created by other users/tabs
    socket.on('device_created', (data: { _id: string; name: string; imeiLikeId: string }) => {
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
