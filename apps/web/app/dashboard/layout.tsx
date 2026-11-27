import Link from 'next/link';
import { cookies } from 'next/headers';
import { redirect } from 'next/navigation';
import { verifyAccessToken } from '@/lib/auth';

export default async function DashboardLayout({ children }: { children: React.ReactNode }) {
  const token = cookies().get('access_token')?.value;
  const payload = token ? await verifyAccessToken(token) : null;
  if (!payload) redirect('/login');

  const handleLogout = async () => {
    'use server';
    cookies().delete('access_token');
    cookies().delete('refresh_token');
    redirect('/login');
  };

  return (
    <div style={{ display: 'flex', minHeight: '100vh', background: '#f4f4f5' }}>
      <aside style={{ width: 240, background: '#18181b', color: '#fff', padding: 24 }}>
        <h2 style={{ marginBottom: 32, fontSize: 20 }}>FleetPulse</h2>
        <nav style={{ display: 'flex', flexDirection: 'column', gap: 16 }}>
          <Link href="/dashboard" style={{ color: '#a1a1aa', textDecoration: 'none' }}>Overview</Link>
          <Link href="/dashboard/devices" style={{ color: '#fff', textDecoration: 'none', fontWeight: 'bold' }}>Devices</Link>
        </nav>
        <form action={handleLogout} style={{ marginTop: 'auto', position: 'absolute', bottom: 24 }}>
          <button type="submit" style={{ background: 'none', border: 'none', color: '#a1a1aa', cursor: 'pointer', padding: 0 }}>
            Sign out
          </button>
        </form>
      </aside>
      <main style={{ flex: 1, padding: 32, overflowY: 'auto' }}>
        {children}
      </main>
    </div>
  );
}
