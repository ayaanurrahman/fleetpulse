#!/usr/bin/env bash
###############################################################################
# FleetPulse — Phase 8 bootstrap
# CSV Export (F8)
###############################################################################

set -eu
set -o pipefail

if [ ! -d "apps/web" ]; then
  echo "✗ Error: Run this script from the root of the fleetpulse directory."
  exit 1
fi

echo "▶ 1. Building the CSV Export API..."
mkdir -p apps/web/app/api/history/export
cat > apps/web/app/api/history/export/route.ts <<'EOF'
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

  const device = await db.collection('devices').findOne({ _id: new (await import('mongodb')).ObjectId(deviceId) });
  const deviceName = device ? device.name.replace(/[^a-z0-9]/gi, '_') : 'unknown';

  // Fetch raw data
  const docs = await db.collection('telemetry')
    .find({
      'meta.deviceId': deviceId,
      'meta.orgId': user.orgId,
      timestamp: { $gte: new Date(start), $lte: new Date(end) },
    })
    .sort({ timestamp: 1 })
    .toArray();

  // Build CSV string
  const headers = ['Timestamp', 'Latitude', 'Longitude', 'Speed (km/h)', 'Heading', 'Ignition', 'Voltage (V)'].join(',');
  
  const rows = docs.map(d => {
    return [
      d.timestamp.toISOString(),
      d.lat,
      d.lng,
      d.speed,
      d.heading,
      d.ignition ? 'ON' : 'OFF',
      d.voltage
    ].join(',');
  });

  const csv = [headers, ...rows].join('\n');

  return new NextResponse(csv, {
    headers: {
      'Content-Type': 'text/csv',
      'Content-Disposition': `attachment; filename="trip_${deviceName}_${start.split('T')[0]}.csv"`,
    },
  });
});
EOF

echo "▶ 2. Adding the Download Button to the UI..."
# We inject the download button next to the device selector
cat > apps/web/app/dashboard/history/HistoryPlayer.tsx <<'EOF'
'use client';
import { useEffect, useRef, useState } from 'react';
import { LineChart, Line, XAxis, YAxis, Tooltip, ResponsiveContainer } from 'recharts';

type Device = { id: string; name: string };
type HistoryPoint = { timestamp: string; lat: number; lng: number; speed: number; voltage: number };

export function HistoryPlayer({ devices }: { devices: Device[] }) {
  const mapContainer = useRef<HTMLDivElement>(null);
  const map = useRef<import('maplibre-gl').Map | null>(null);
  
  const [selectedDevice, setSelectedDevice] = useState(devices[0]?.id || '');
  const [range, setRange] = useState('1h'); // '15m', '1h', '24h'
  const [data, setData] = useState<HistoryPoint[]>([]);
  const [currentIndex, setCurrentIndex] = useState(0);
  const [loading, setLoading] = useState(false);

  // Compute start/end dates based on range
  const getTimeRange = () => {
    const end = new Date();
    const start = new Date();
    if (range === '15m') start.setMinutes(end.getMinutes() - 15);
    if (range === '1h') start.setHours(end.getHours() - 1);
    if (range === '24h') start.setHours(end.getHours() - 24);
    return { start: start.toISOString(), end: end.toISOString() };
  };

  // Fetch data when device or range changes
  useEffect(() => {
    if (!selectedDevice) return;
    setLoading(true);

    const { start, end } = getTimeRange();

    fetch(`/api/history?deviceId=${selectedDevice}&start=${start}&end=${end}`)
      .then(res => res.json())
      .then((resData: HistoryPoint[]) => {
        setData(resData);
        setCurrentIndex(resData.length > 0 ? resData.length - 1 : 0);
        setLoading(false);
      });
  }, [selectedDevice, range]);

  // Initialize Map
  useEffect(() => {
    if (map.current || !mapContainer.current) return;

    import('maplibre-gl').then((maplibregl) => {
      if (!mapContainer.current) return;
      maplibregl.setWorkerUrl('/maplibre-gl-worker.js');

      map.current = new maplibregl.Map({
        container: mapContainer.current,
        style: 'https://basemaps.cartocdn.com/gl/positron-gl-style/style.json',
        center: [23.9, 54.9],
        zoom: 12,
      });

      map.current.on('load', () => {
        if (!map.current) return;

        // Route Line
        map.current.addSource('route', {
          type: 'geojson',
          data: { type: 'FeatureCollection', features: [] }
        });
        map.current.addLayer({
          id: 'route-line',
          type: 'line',
          source: 'route',
          layout: { 'line-join': 'round', 'line-cap': 'round' },
          paint: { 'line-color': '#3b82f6', 'line-width': 4 }
        });

        // Moving Marker
        if (!map.current.hasImage('playback-icon')) {
          const size = 24; const canvas = document.createElement('canvas');
          canvas.width = size; canvas.height = size;
          const ctx = canvas.getContext('2d');
          if (ctx) {
            ctx.beginPath(); ctx.arc(12, 12, 8, 0, 2 * Math.PI);
            ctx.fillStyle = '#ef4444'; ctx.fill();
            ctx.strokeStyle = '#fff'; ctx.lineWidth = 2; ctx.stroke();
            map.current.addImage('playback-icon', ctx.getImageData(0, 0, size, size));
          }
        }
        map.current.addSource('marker', { type: 'geojson', data: { type: 'FeatureCollection', features: [] } });
        map.current.addLayer({
          id: 'marker-point',
          type: 'symbol',
          source: 'marker',
          layout: { 'icon-image': 'playback-icon', 'icon-size': 1.5 }
        });
      });
    });

    return () => { if (map.current) { map.current.remove(); map.current = null; } };
  }, []);

  // Update Map when data or index changes
  useEffect(() => {
    if (!map.current) return;

    if (data.length > 0 && map.current.getSource('route')) {
      const coords = data.map(d => [d.lng, d.lat]);
      
      (map.current.getSource('route') as import('maplibre-gl').GeoJSONSource).setData({
        type: 'FeatureCollection',
        features: [{ type: 'Feature', geometry: { type: 'LineString', coordinates: coords }, properties: {} }]
      });

      const current = data[currentIndex];
      if (current) {
        (map.current.getSource('marker') as import('maplibre-gl').GeoJSONSource).setData({
          type: 'FeatureCollection',
          features: [{ type: 'Feature', geometry: { type: 'Point', coordinates: [current.lng, current.lat] }, properties: {} }]
        });

        if (currentIndex === data.length - 1) {
          map.current.flyTo({ center: [current.lng, current.lat], zoom: 14 });
        }
      }
    }
  }, [data, currentIndex]);

  const handleExport = () => {
    const { start, end } = getTimeRange();
    const url = `/api/history/export?deviceId=${selectedDevice}&start=${start}&end=${end}`;
    
    // Create a temporary anchor element to trigger the browser's download behavior
    const a = document.createElement('a');
    a.href = url;
    a.download = `trip_export_${range}.csv`;
    document.body.appendChild(a);
    a.click();
    document.body.removeChild(a);
  };

  const chartData = data.map(d => ({
    ...d,
    time: new Date(d.timestamp).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })
  }));

  const currentPoint = data[currentIndex];

  return (
    <div style={{ flex: 1, display: 'flex', flexDirection: 'column', gap: 16 }}>
      {/* Controls */}
      <div style={{ display: 'flex', gap: 16, background: '#fff', padding: 16, borderRadius: 8, alignItems: 'flex-end' }}>
        <div>
          <label style={{ display: 'block', fontSize: 12, color: '#666', marginBottom: 4 }}>Device</label>
          <select value={selectedDevice} onChange={e => setSelectedDevice(e.target.value)} style={{ padding: 8, borderRadius: 4, border: '1px solid #ccc', minWidth: 200 }}>
            {devices.map(d => <option key={d.id} value={d.id}>{d.name}</option>)}
          </select>
        </div>
        <div>
          <label style={{ display: 'block', fontSize: 12, color: '#666', marginBottom: 4 }}>Time Range</label>
          <select value={range} onChange={e => setRange(e.target.value)} style={{ padding: 8, borderRadius: 4, border: '1px solid #ccc' }}>
            <option value="15m">Last 15 Minutes</option>
            <option value="1h">Last 1 Hour</option>
            <option value="24h">Last 24 Hours</option>
          </select>
        </div>
        <div style={{ marginLeft: 'auto' }}>
          <button 
            onClick={handleExport}
            disabled={data.length === 0 || loading}
            style={{ 
              padding: '8px 16px', 
              background: data.length === 0 ? '#ccc' : '#000', 
              color: '#fff', 
              border: 'none', 
              borderRadius: 4, 
              cursor: data.length === 0 ? 'not-allowed' : 'pointer',
              fontWeight: 'bold'
            }}
          >
            ↓ Export CSV
          </button>
        </div>
      </div>

      {/* Map and Charts side-by-side */}
      <div style={{ flex: 1, display: 'flex', gap: 16 }}>
        <div style={{ flex: 2, position: 'relative', borderRadius: 8, overflow: 'hidden', border: '1px solid #ddd' }}>
          <div ref={mapContainer} style={{ width: '100%', height: '100%' }} />
        </div>
        
        <div style={{ flex: 1, display: 'flex', flexDirection: 'column', gap: 16 }}>
          <div style={{ background: '#fff', padding: 16, borderRadius: 8, flex: 1 }}>
            <h3 style={{ margin: '0 0 16px 0', fontSize: 14 }}>Speed (km/h)</h3>
            <ResponsiveContainer width="100%" height="80%">
              <LineChart data={chartData}>
                <XAxis dataKey="time" hide />
                <YAxis domain={['auto', 'auto']} width={30} fontSize={12} />
                <Tooltip />
                <Line type="monotone" dataKey="speed" stroke="#3b82f6" dot={false} isAnimationActive={false} />
              </LineChart>
            </ResponsiveContainer>
          </div>
          <div style={{ background: '#fff', padding: 16, borderRadius: 8, flex: 1 }}>
            <h3 style={{ margin: '0 0 16px 0', fontSize: 14 }}>Voltage (V)</h3>
            <ResponsiveContainer width="100%" height="80%">
              <LineChart data={chartData}>
                <XAxis dataKey="time" hide />
                <YAxis domain={['auto', 'auto']} width={30} fontSize={12} />
                <Tooltip />
                <Line type="monotone" dataKey="voltage" stroke="#16a34a" dot={false} isAnimationActive={false} />
              </LineChart>
            </ResponsiveContainer>
          </div>
        </div>
      </div>

      {/* Scrubber */}
      <div style={{ background: '#fff', padding: 16, borderRadius: 8 }}>
        {loading ? (
          <p style={{ margin: 0, textAlign: 'center', color: '#666' }}>Loading trip data...</p>
        ) : data.length === 0 ? (
          <p style={{ margin: 0, textAlign: 'center', color: '#666' }}>No data found for this time range.</p>
        ) : (
          <>
            <div style={{ display: 'flex', justifyContent: 'space-between', marginBottom: 8, fontSize: 14 }}>
              <strong>{currentPoint ? new Date(currentPoint.timestamp).toLocaleString() : ''}</strong>
              <span>{currentPoint ? `${Math.round(currentPoint.speed)} km/h · ${currentPoint.voltage.toFixed(1)}V` : ''}</span>
            </div>
            <input
              type="range"
              min={0}
              max={data.length - 1}
              value={currentIndex}
              onChange={e => setCurrentIndex(Number(e.target.value))}
              style={{ width: '100%', cursor: 'pointer' }}
            />
          </>
        )}
      </div>
    </div>
  );
}
EOF

echo "▶ 3. Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Phase 8: CSV Export functionality"
fi

echo ""
echo "✅  Phase 8 complete."
echo "1. Stop your dev server (Ctrl+C)."
echo "2. Run 'pnpm dev'."
echo "3. Go to http://localhost:3000/dashboard/history"
echo "4. Click the '↓ Export CSV' button."