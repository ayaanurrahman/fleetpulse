import type { ReactNode } from 'react';

export const metadata = {
  title: 'FleetPulse',
  description: 'Real-time IoT fleet dashboard',
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en">
      <body style={{ margin: 0, fontFamily: 'system-ui, sans-serif' }}>{children}</body>
    </html>
  );
}
