import Link from 'next/link';
import { cookies } from 'next/headers';
import { redirect } from 'next/navigation';
import { verifyAccessToken } from '@/lib/auth';

export default async function DashboardLayout({ children }: { children: React.ReactNode }) {
  const cookieStore = await cookies();
  const token = cookieStore.get('access_token')?.value;
  const payload = token ? await verifyAccessToken(token) : null;
  if (!payload) redirect('/login');

  const handleLogout = async () => {
    'use server';
    const store = await cookies();
    store.delete('access_token');
    store.delete('refresh_token');
    redirect('/login');
  };

  return (
    <div style={{ display: 'flex', height: 'calc(100vh - 57px)', background: '#f4f4f5' }}>
      <aside style={{ width: 240, background: '#18181b', color: '#fff', padding: 24, display: 'flex', flexDirection: 'column' }}>
        <nav style={{ display: 'flex', flexDirection: 'column', gap: 16, flex: 1 }}>
          <Link href="/dashboard" style={{ color: '#fff', textDecoration: 'none', fontWeight: 'bold' }}>Overview</Link>
          <Link href="/dashboard/devices" style={{ color: '#a1a1aa', textDecoration: 'none' }}>Devices</Link>
          <Link href="/dashboard/alerts" style={{ color: '#a1a1aa', textDecoration: 'none' }}>Alerts</Link>
          <Link href="/dashboard/rules" style={{ color: '#a1a1aa', textDecoration: 'none' }}>Rules</Link>
          <Link href="/dashboard/history" style={{ color: '#a1a1aa', textDecoration: 'none' }}>History</Link>
        </nav>
        <form action={handleLogout}>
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
