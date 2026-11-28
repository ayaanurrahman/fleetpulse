'use client';
import { useEffect, useState } from 'react';
import { io } from 'socket.io-client';
import { useLanguage } from './LanguageProvider';

type Stats = { onlineCount: number; totalDevices: number; avgSpeed: number; distanceToday: string; openAlerts: number };
type TelemetryEvent = { speed: number };

export function OverviewCards({ initialStats }: { initialStats: Stats }) {
  const [stats, setStats] = useState(initialStats);
  const { t } = useLanguage();

  useEffect(() => {
    const socket = io('http://localhost:9091', { withCredentials: true });
    socket.on('telemetry', (data: TelemetryEvent) => {
      setStats(prev => ({
        ...prev,
        avgSpeed: Math.round((prev.avgSpeed * 0.9) + (data.speed * 0.1)),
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
        <p style={labelStyle}>{t.online}</p>
        <p style={valueStyle}>{stats.onlineCount} <span style={{ fontSize: 16, color: '#a1a1aa', fontWeight: 'normal' }}>/ {stats.totalDevices}</span></p>
      </div>
      <div style={cardStyle}>
        <p style={labelStyle}>{t.avgSpeed}</p>
        <p style={valueStyle}>{stats.avgSpeed} <span style={{ fontSize: 16, color: '#a1a1aa', fontWeight: 'normal' }}>km/h</span></p>
      </div>
      <div style={cardStyle}>
        <p style={labelStyle}>{t.distanceToday}</p>
        <p style={valueStyle}>{stats.distanceToday}</p>
      </div>
      <div style={cardStyle}>
        <p style={labelStyle}>{t.openAlerts}</p>
        <p style={{ ...valueStyle, color: stats.openAlerts > 0 ? '#ef4444' : '#18181b' }}>{stats.openAlerts}</p>
      </div>
    </div>
  );
}
