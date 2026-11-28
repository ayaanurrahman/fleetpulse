#!/usr/bin/env bash
set -eu

echo "▶ Replacing Mapbox Draw with native MapLibre polygon drawing..."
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

  // Drawing state
  const [isDrawing, setIsDrawing] = useState(false);
  const [polygonCoords, setPolygonCoords] = useState<[number, number][]>([]);

  // Initialize Map
  useEffect(() => {
    if (map.current || !mapContainer.current) return;

    import('maplibre-gl').then((maplibregl) => {
      if (!mapContainer.current) return;

      maplibregl.setWorkerUrl('/maplibre-gl-worker.js');

      map.current = new maplibregl.Map({
        container: mapContainer.current,
        style: 'https://basemaps.cartocdn.com/gl/positron-gl-style/style.json',
        center: [23.9, 54.9], zoom: 12,
      });

      map.current.on('load', () => {
        if (!map.current) return;

        try {
          // 1. Draw Car Icon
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

          // 2. Fleet Layer
          if (!map.current.getSource('fleet')) {
            map.current.addSource('fleet', { type: 'geojson', data: { type: 'FeatureCollection', features: [] }, cluster: true, clusterMaxZoom: 14, clusterRadius: 50 });
            map.current.addLayer({ id: 'clusters', type: 'circle', source: 'fleet', filter: ['has', 'point_count'], paint: { 'circle-color': '#3b82f6', 'circle-radius': ['step', ['get', 'point_count'], 20, 10, 30, 50, 40], 'circle-stroke-width': 2, 'circle-stroke-color': '#fff' } });
            map.current.addLayer({ id: 'cluster-count', type: 'symbol', source: 'fleet', filter: ['has', 'point_count'], layout: { 'text-field': '{point_count_abbreviated}', 'text-font': ['DIN Offc Pro Medium', 'Arial Unicode MS Bold'], 'text-size': 12 }, paint: { 'text-color': '#fff' } });
            map.current.addLayer({ id: 'unclustered-point', type: 'symbol', source: 'fleet', filter: ['!', ['has', 'point_count']], layout: { 'icon-image': 'car-icon', 'icon-rotate': ['get', 'heading'], 'icon-rotation-alignment': 'map', 'icon-allow-overlap': true, 'icon-size': 1.2 } });

            map.current.on('click', 'unclustered-point', (e) => {
              if (!e.features || !e.features[0] || !map.current) return;
              const feature = e.features[0];
              if (feature.geometry.type !== 'Point') return;
              const coords = feature.geometry as GeoJSON.Point;
              const props = feature.properties;
              if (!props || !coords) return;

              new maplibregl.Popup().setLngLat(coords.coordinates as [number, number]).setHTML(`<div style="font-family: sans-serif; font-size: 14px;"><strong style="font-size: 16px;">${props.name}</strong><br/><hr style="margin: 8px 0;"/>Speed: ${Math.round(props.speed)} km/h<br/>Ignition: ${props.ignition ? 'ON' : 'OFF'}<br/>Voltage: ${Number(props.voltage).toFixed(1)} V<br/>Last seen: ${new Date(props.lastSeen).toLocaleTimeString()}</div>`).addTo(map.current);
            });
          }

          // 3. Draft Geofence Layer (for drawing)
          if (!map.current.getSource('draft-geofence')) {
            map.current.addSource('draft-geofence', { type: 'geojson', data: { type: 'FeatureCollection', features: [] } });
            map.current.addLayer({ id: 'draft-geofence-fill', type: 'fill', source: 'draft-geofence', paint: { 'fill-color': '#22c55e', 'fill-opacity': 0.2 } });
            map.current.addLayer({ id: 'draft-geofence-line', type: 'line', source: 'draft-geofence', paint: { 'line-color': '#16a34a', 'line-width': 2 } });
          }

        } catch (err) { console.error('Failed to load map assets', err); }
      });
    });

    return () => { if (map.current) { map.current.remove(); map.current = null; } };
  }, []);

  // Listen to map clicks for drawing
  useEffect(() => {
    const mapInstance = map.current;
    if (!mapInstance) return;

    const handleMapClick = (e: import('maplibre-gl').MapMouseEvent) => {
      if (!isDrawing) return;
      setPolygonCoords(prev => [...prev, [e.lngLat.lng, e.lngLat.lat]]);
    };

    mapInstance.on('click', handleMapClick);
    return () => { mapInstance.off('click', handleMapClick); };
  }, [isDrawing]);

  // Update Draft Polygon Source
  useEffect(() => {
    if (!map.current || !map.current.getSource('draft-geofence')) return;
    
    if (polygonCoords.length === 0) {
      (map.current.getSource('draft-geofence') as import('maplibre-gl').GeoJSONSource).setData({ type: 'FeatureCollection', features: [] });
      return;
    }

    const features: GeoJSON.Feature[] = [];
    // Draw lines between points
    if (polygonCoords.length > 1) {
      features.push({
        type: 'Feature',
        geometry: { type: 'LineString', coordinates: polygonCoords },
        properties: {}
      });
    }
    // Draw the polygon if closed (3+ points)
    if (polygonCoords.length > 2) {
      features.push({
        type: 'Feature',
        geometry: { type: 'Polygon', coordinates: [[...polygonCoords, polygonCoords[0]]] },
        properties: {}
      });
    }

    (map.current.getSource('draft-geofence') as import('maplibre-gl').GeoJSONSource).setData({
      type: 'FeatureCollection',
      features
    });
  }, [polygonCoords]);

  const startDrawing = () => {
    setPolygonCoords([]);
    setIsDrawing(true);
  };

  const cancelDrawing = () => {
    setIsDrawing(false);
    setPolygonCoords([]);
    if (map.current && map.current.getSource('draft-geofence')) {
      (map.current.getSource('draft-geofence') as import('maplibre-gl').GeoJSONSource).setData({ type: 'FeatureCollection', features: [] });
    }
  };

  const saveGeofence = async () => {
    if (polygonCoords.length < 3) return;
    const name = prompt('Geofence Name:');
    if (!name) return;

    const geometry = {
      type: 'Polygon',
      coordinates: [[...polygonCoords, polygonCoords[0]]] // close the polygon
    };

    await fetch('/api/geofences', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ name, geometry }),
    });

    cancelDrawing(); // Reset state
    alert('Geofence saved!');
  };

  // Socket.io Listener
  useEffect(() => {
    const socket = io('http://localhost:9091', { withCredentials: true });
    socket.on('telemetry', (data: TelemetryEvent) => {
      setDevices(prev => ({ ...prev, [data.meta.deviceId]: { id: data.meta.deviceId, name: prev[data.meta.deviceId]?.name || 'Unknown', lat: data.lat, lng: data.lng, speed: data.speed, heading: data.heading, ignition: data.ignition, voltage: data.voltage, lastSeen: data.timestamp } }));
    });
    return () => { socket.disconnect(); };
  }, []);

  // Update Map Source when devices change
  useEffect(() => {
    if (!map.current || !map.current.getSource('fleet')) return;
    const features = Object.values(devices).map(d => ({ type: 'Feature' as const, geometry: { type: 'Point' as const, coordinates: [d.lng, d.lat] }, properties: { id: d.id, name: d.name, speed: d.speed, heading: d.heading, ignition: d.ignition, voltage: d.voltage, lastSeen: d.lastSeen } }));
    (map.current.getSource('fleet') as import('maplibre-gl').GeoJSONSource).setData({ type: 'FeatureCollection', features });
  }, [devices]);

  return (
    <div style={{ position: 'relative', width: '100%', height: '100%' }}>
      {/* Native Drawing Controls */}
      <div style={{ position: 'absolute', top: 16, left: 16, zIndex: 10, background: '#fff', padding: 8, borderRadius: 8, boxShadow: '0 2px 4px rgba(0,0,0,0.2)', display: 'flex', gap: 8 }}>
        {!isDrawing ? (
          <button onClick={startDrawing} style={{ padding: '8px 16px', background: '#3b82f6', color: '#fff', border: 'none', borderRadius: 4, cursor: 'pointer', fontWeight: 'bold' }}>+ Draw Geofence</button>
        ) : (
          <>
            <span style={{ fontSize: 14, alignSelf: 'center', color: '#666', marginRight: 8 }}>Click map to draw.</span>
            <button onClick={saveGeofence} disabled={polygonCoords.length < 3} style={{ padding: '8px 16px', background: polygonCoords.length < 3 ? '#ccc' : '#16a34a', color: '#fff', border: 'none', borderRadius: 4, cursor: polygonCoords.length < 3 ? 'not-allowed' : 'pointer', fontWeight: 'bold' }}>Save</button>
            <button onClick={cancelDrawing} style={{ padding: '8px 16px', background: '#ef4444', color: '#fff', border: 'none', borderRadius: 4, cursor: 'pointer', fontWeight: 'bold' }}>Cancel</button>
          </>
        )}
      </div>

      {/* The Map Container */}
      <div ref={mapContainer} style={{ width: '100%', height: '100%', borderRadius: 8, overflow: 'hidden' }} />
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
  git commit -qm "Fix: Replace Mapbox Draw with native MapLibre polygon drawing"
fi

echo ""
echo "✅  Native drawing fix applied."
echo "1. Stop your dev server (Ctrl+C)."
echo "2. Run 'pnpm dev'."
echo "3. Go to the map and click '+ Draw Geofence'."