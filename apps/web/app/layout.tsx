import type { ReactNode } from 'react';
import 'maplibre-gl/dist/maplibre-gl.css';
import '@mapbox/mapbox-gl-draw/dist/mapbox-gl-draw.css';
import './globals.css';

export const metadata = {
  title: 'FleetPulse',
  description: 'Real-time IoT fleet dashboard',
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en">
      <body style={{ margin: 0, fontFamily: 'system-ui, sans-serif', background: '#f9f9f9' }}>
        <header style={{ background: '#fff', padding: '16px 32px', borderBottom: '1px solid #ddd' }}>
          <strong>FleetPulse</strong>
        </header>
        <main>{children}</main>
      </body>
    </html>
  );
}
