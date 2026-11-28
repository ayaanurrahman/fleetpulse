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
