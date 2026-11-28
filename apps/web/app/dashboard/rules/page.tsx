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
