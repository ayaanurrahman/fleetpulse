#!/usr/bin/env bash
###############################################################################
# FleetPulse — Phase 11 (Stretch Goal)
# Lithuanian & English UI (i18n)
###############################################################################

set -eu
set -o pipefail

if [ ! -d "apps/web" ]; then
  echo "✗ Error: Run this script from the root of the fleetpulse directory."
  exit 1
fi

echo "▶ 1. Creating the dictionaries..."
mkdir -p apps/web/lib/i18n

cat > apps/web/lib/i18n/dictionaries.ts <<'EOF'
export const dictionaries = {
  en: {
    overview: 'Overview',
    devices: 'Devices',
    alerts: 'Alerts',
    rules: 'Rules',
    history: 'History',
    signOut: 'Sign out',
    online: 'Online',
    avgSpeed: 'Avg Speed',
    distanceToday: 'Distance Today',
    openAlerts: 'Open Alerts',
    fleet: 'Fleet',
    liveMap: 'Live Map',
    status: 'Status',
    name: 'Name',
    imei: 'IMEI / ID',
    actions: 'Actions',
    addDevice: '+ Add Device',
    delete: 'Delete',
    acknowledge: 'Acknowledge',
    acknowledged: '✓ Acknowledged',
    drawGeofence: '+ Draw Geofence',
    save: 'Save',
    cancel: 'Cancel',
    tripPlayback: 'Trip Playback',
    exportCsv: '↓ Export CSV',
    timeRange: 'Time Range',
    device: 'Device',
    speed: 'Speed',
    voltage: 'Voltage',
    language: 'Language',
  },
  lt: {
    overview: 'Apžvalga',
    devices: 'Įrenginiai',
    alerts: 'Pranešimai',
    rules: 'Taisyklės',
    history: 'Istorija',
    signOut: 'Atsijungti',
    online: 'Prisijungę',
    avgSpeed: 'Vid. greitis',
    distanceToday: 'Rida šiandien',
    openAlerts: 'Aktyvūs pranešimai',
    fleet: 'Parkas',
    liveMap: 'Tiesioginis žemėlapis',
    status: 'Būsena',
    name: 'Pavadinimas',
    imei: 'IMEI / ID',
    actions: 'Veiksmai',
    addDevice: '+ Pridėti įrenginį',
    delete: 'Ištrinti',
    acknowledge: 'Patvirtinti',
    acknowledged: '✓ Patvirtinta',
    drawGeofence: '+ Piešti geografinę zoną',
    save: 'Išsaugoti',
    cancel: 'Atšaukti',
    tripPlayback: 'Kelionės atkūrimas',
    exportCsv: '↓ Eksportuoti CSV',
    timeRange: 'Laiko intervalas',
    device: 'Įrenginys',
    speed: 'Greitis',
    voltage: 'Įtampa',
    language: 'Kalba',
  }
};

export type Dictionary = typeof dictionaries.en;
export type Locale = keyof typeof dictionaries;
EOF

echo "▶ 2. Creating the Language Provider..."
cat > apps/web/components/LanguageProvider.tsx <<'EOF'
'use client';
import { createContext, useContext, useEffect, useState } from 'react';
import { dictionaries, Dictionary, Locale } from '@/lib/i18n/dictionaries';

type LanguageContextType = {
  locale: Locale;
  t: Dictionary;
  setLocale: (loc: Locale) => void;
};

const LanguageContext = createContext<LanguageContextType | null>(null);

export function LanguageProvider({ children }: { children: React.ReactNode }) {
  const [locale, setLocaleState] = useState<Locale>('en');

  useEffect(() => {
    const saved = localStorage.getItem('fleetpulse_lang') as Locale;
    if (saved && (saved === 'en' || saved === 'lt')) {
      setLocaleState(saved);
    }
  }, []);

  const setLocale = (loc: Locale) => {
    setLocaleState(loc);
    localStorage.setItem('fleetpulse_lang', loc);
  };

  return (
    <LanguageContext.Provider value={{ locale, t: dictionaries[locale], setLocale }}>
      {children}
    </LanguageContext.Provider>
  );
}

export function useLanguage() {
  const ctx = useContext(LanguageContext);
  if (!ctx) throw new Error('useLanguage must be used within LanguageProvider');
  return ctx;
}
EOF

echo "▶ 3. Wrapping the Dashboard Layout and adding the Language Toggle..."
cat > apps/web/app/dashboard/layout.tsx <<'EOF'
import Link from 'next/link';
import { cookies } from 'next/headers';
import { redirect } from 'next/navigation';
import { verifyAccessToken } from '@/lib/auth';
import { LanguageProvider } from '@/components/LanguageProvider';
import { Sidebar } from '@/components/Sidebar';

export default async function DashboardLayout({ children }: { children: React.ReactNode }) {
  const cookieStore = await cookies();
  const token = cookieStore.get('access_token')?.value;
  const payload = token ? await verifyAccessToken(token) : null;
  if (!payload) redirect('/login');

  return (
    <LanguageProvider>
      <div style={{ display: 'flex', height: 'calc(100vh - 57px)', background: '#f4f4f5' }}>
        <Sidebar />
        <main style={{ flex: 1, padding: 32, overflowY: 'auto' }}>
          {children}
        </main>
      </div>
    </LanguageProvider>
  );
}
EOF

cat > apps/web/components/Sidebar.tsx <<'EOF'
'use client';
import Link from 'next/link';
import { useLanguage } from './LanguageProvider';

export function Sidebar() {
  const { t, locale, setLocale } = useLanguage();

  const handleLogout = async () => {
    await fetch('/api/auth/logout', { method: 'POST' });
    window.location.href = '/login';
  };

  return (
    <aside style={{ width: 240, background: '#18181b', color: '#fff', padding: 24, display: 'flex', flexDirection: 'column' }}>
      <nav style={{ display: 'flex', flexDirection: 'column', gap: 16, flex: 1 }}>
        <Link href="/dashboard" style={{ color: '#fff', textDecoration: 'none', fontWeight: 'bold' }}>{t.overview}</Link>
        <Link href="/dashboard/devices" style={{ color: '#a1a1aa', textDecoration: 'none' }}>{t.devices}</Link>
        <Link href="/dashboard/alerts" style={{ color: '#a1a1aa', textDecoration: 'none' }}>{t.alerts}</Link>
        <Link href="/dashboard/rules" style={{ color: '#a1a1aa', textDecoration: 'none' }}>{t.rules}</Link>
        <Link href="/dashboard/history" style={{ color: '#a1a1aa', textDecoration: 'none' }}>{t.history}</Link>
      </nav>
      
      <div style={{ marginBottom: 16 }}>
        <div style={{ fontSize: 12, color: '#71717a', marginBottom: 4 }}>{t.language}</div>
        <div style={{ display: 'flex', gap: 8 }}>
          <button onClick={() => setLocale('en')} style={{ background: locale === 'en' ? '#3b82f6' : 'transparent', color: '#fff', border: '1px solid #3f3f46', padding: '4px 8px', borderRadius: 4, cursor: 'pointer', fontSize: 12 }}>EN</button>
          <button onClick={() => setLocale('lt')} style={{ background: locale === 'lt' ? '#3b82f6' : 'transparent', color: '#fff', border: '1px solid #3f3f46', padding: '4px 8px', borderRadius: 4, cursor: 'pointer', fontSize: 12 }}>LT</button>
        </div>
      </div>

      <button onClick={handleLogout} style={{ background: 'none', border: 'none', color: '#a1a1aa', cursor: 'pointer', padding: 0, textAlign: 'left' }}>
        {t.signOut}
      </button>
    </aside>
  );
}
EOF

echo "▶ 4. Updating Overview Cards to use Translations..."
cat > apps/web/components/OverviewCards.tsx <<'EOF'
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
EOF

echo "▶ 5. Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Phase 11: Lithuanian & English UI (Stretch Goal)"
fi

echo ""
echo "✅  Phase 11 complete."
echo "Restart 'pnpm dev' and check the bottom-left of the sidebar for the EN/LT toggle!"