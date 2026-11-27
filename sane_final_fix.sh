#!/usr/bin/env bash
set -eu

echo "▶ 1. Locating and copying the MapLibre worker..."
mkdir -p apps/web/public

# Find the worker file wherever pnpm put it (apps/web/node_modules or .pnpm store)
WORKER_FILE=$(find apps/web/node_modules/.pnpm -name "maplibre-gl-csp-worker.js" | head -n 1)

if [ -z "$WORKER_FILE" ]; then
  echo "✗ Could not find worker file!"
  exit 1
fi

cp "$WORKER_FILE" apps/web/public/maplibre-gl-worker.js
echo "   Copied to apps/web/public/maplibre-gl-worker.js"

echo "▶ 2. Updating FleetMap to use the static worker and base64 image..."
cat > apps/web/components/FleetMap.tsx <<'EOF'
'use client';
import { useEffect, useRef, useState } from 'react';
import { io } from 'socket.io-client';

// Base64 encoded SVG prevents the decoder error
const CAR_ICON = 'data:image/svg+xml;base64,PHN2ZyB3aWR0aD0iMjQiIGhlaWdodD0iMjQiIHZpZXdCb3g9IjAgMCAyNCAyNCIgZmlsbD0ibm9uZSIgeG1sbnM9Imh0dHA6Ly93d3cudzMub3JnLzIwMDAvc3ZnIj48cGF0aCBkPSJNMTIgMkwyMiAyMEgyTDEyIDJaIiBmaWxsPSIjM2I4MmY2IiBzdHJva2U9IiMxZTNhOGEiIHN0cm9rZS13aWR0aD0iMiIvPjwvc3ZnPg==';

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
  const map = useRef<import('maplibre-gl').Map | null>(null);
  const [devices, setDevices] = useState<Record<string, DevicePosition>>(() => {
    const initial: Record<string, DevicePosition> = {};
    initialDevices.forEach(d => initial[d.id] = d);
    return initial;
  });

  // Initialize Map
  useEffect(() => {
    if (map.current || !mapContainer.current) return;

    import('maplibre-gl').then(async (maplibregl) => {
      if (!mapContainer.current) return;

      // Point to the file we just copied to /public
      maplibregl.setWorkerUrl('/maplibre-gl-worker.js');

      map.current = new maplibregl.Map({
        container: mapContainer.current,
        style: 'https://basemaps.cartocdn.com/gl/positron-gl-style/style.json',
        center: [23.9, 54.9], // Kaunas
        zoom: 12,
      });

      map.current.on('load', async () => {
        if (!map.current) return;

        try {
          const image = await map.current.loadImage(CAR_ICON);
          if (!map.current.hasImage('car-icon')) {
            map.current.addImage('car-icon', image.data);
          }

          map.current.addSource('fleet', {
            type: 'geojson',
            data: { type: 'FeatureCollection', features: [] },
            cluster: true,
            clusterMaxZoom: 14,
            clusterRadius: 50,
          });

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

          map.current.on('click', 'unclustered-point', (e) => {
            if (!e.features || !e.features[0] || !map.current) return;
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
              .addTo(map.current);
          });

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
    });

    return () => {
      if (map.current) {
        map.current.remove();
        map.current = null;
      }
    };
  }, []);

  // Socket.io Listener
  useEffect(() => {
    const socket = io('http://localhost:9091', { withCredentials: true });

    socket.on('telemetry', (data: TelemetryEvent) => {
      setDevices(prev => ({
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
      }));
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

    (map.current.getSource('fleet') as import('maplibre-gl').GeoJSONSource).setData({
      type: 'FeatureCollection',
      features,
    });
  }, [devices]);

  return (
    <div ref={mapContainer} style={{ width: '100%', height: '100%', borderRadius: 8, overflow: 'hidden' }} />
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
  git commit -qm "Fix: MapLibre worker location and base64 image decoding"
fi

echo ""
echo "✅  MapLibre fixes applied."
echo "Restart 'pnpm dev' and refresh the dashboard."