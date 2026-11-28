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
