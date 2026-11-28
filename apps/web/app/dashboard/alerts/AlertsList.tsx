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
