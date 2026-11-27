#!/usr/bin/env bash
set -eu

echo "▶ Fixing MapLibre GL v6 API changes in FleetMap.tsx..."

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

type TelemetryEvent = {
  meta: { orgId: string; deviceId: string };
  timestamp: string;
  lat: number;
  lng: number;
  speed: number;
  heading: number;
  ignition: boolean;
  voltage: number;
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

    map.current.on('load', async () => {
      if (!map.current) return;

      try {
        // Load Icon (MapLibre v6 uses Promises)
        const image = await map.current.loadImage(CAR_ICON);
        if (!map.current.hasImage('car-icon')) {
          map.current.addImage('car-icon', image.data);
        }

        // Add Source with Clustering
        map.current.addSource('fleet', {
          type: 'geojson',
          data: { type: 'FeatureCollection', features: [] },
          cluster: true,
          clusterMaxZoom: 14,
          clusterRadius: 50,
        });

        // Add Cluster Layer
        map.current.addLayer({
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
        map.current.addLayer({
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
        map.current.addLayer({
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
        map.current.on('click', 'unclustered-point', (e) => {
          if (!e.features || !e.features[0]) return;
          
          const feature = e.features[0];
          const coords = feature.geometry as { coordinates: [number, number] };
          const props = feature.properties;
          
          if (!props || !coords) return;

          new maplibregl.Popup()
            .setLngLat(coords.coordinates)
            .setHTML(`
              <div style="font-family: sans-serif; font-size: 14px;">
                <strong style="font-size: 16px;">${props.name}</strong><br/>
                <hr style="margin: 8px 0;"/>
                Speed: ${Math.round(props.speed)} km/h<br/>
                Ignition: ${props.ignition ? 'ON' : 'OFF'}<br/>
                Voltage: ${Number(props.voltage).toFixed(1)} V<br/>
                Last seen: ${new Date(props.lastSeen).toLocaleTimeString()}
              </div>
            `)
            .addTo(map.current!);
        });

        // Change cursor on hover
        map.current.on('mouseenter', 'unclustered-point', () => {
          if (map.current) map.current.getCanvas().style.cursor = 'pointer';
        });
        map.current.on('mouseleave', 'unclustered-point', () => {
          if (map.current) map.current.getCanvas().style.cursor = '';
        });
      } catch (err) {
        console.error('Failed to load map image', err);
      }
    });
  }, []);

  // Socket.io Listener
  useEffect(() => {
    const socket = io('http://localhost:9091', { withCredentials: true });

    socket.on('telemetry', (data: TelemetryEvent) => {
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

echo "▶ Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Phase 5 Fix: MapLibre v6 loadImage API and strict null checks"
fi

echo ""
echo "✅  Phase 5 completely green!"
echo "Run 'pnpm dev' and go to http://localhost:3000/dashboard"