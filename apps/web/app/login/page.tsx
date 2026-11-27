'use client';
import { useState } from 'react';
import { useRouter } from 'next/navigation';

export default function LoginPage() {
  const router = useRouter();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [error, setError] = useState('');

  const handleLogin = async (e: React.FormEvent) => {
    e.preventDefault();
    setError('');
    const res = await fetch('/api/auth/login', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email, password }),
    });
    if (res.ok) {
      router.push('/dashboard');
      router.refresh();
    } else {
      const data = await res.json();
      setError(data.error || 'Login failed');
    }
  };

  const handleDemo = async () => {
    setError('');
    const res = await fetch('/api/auth/demo', { method: 'POST' });
    if (res.ok) {
      router.push('/dashboard');
      router.refresh();
    } else {
      setError('Demo user not found. Run: pnpm --filter @fleetpulse/web exec tsx scripts/seed.ts');
    }
  };

  return (
    <div style={{ maxWidth: 400 }}>
      <h2>Log In</h2>
      {error && <p style={{ color: 'red', fontSize: 14 }}>{error}</p>}
      <form onSubmit={handleLogin} style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
        <input type="email" placeholder="Email" value={email} onChange={e => setEmail(e.target.value)} required style={{ padding: 8 }} />
        <input type="password" placeholder="Password" value={password} onChange={e => setPassword(e.target.value)} required style={{ padding: 8 }} />
        <button type="submit" style={{ padding: 10, background: '#000', color: '#fff', border: 'none', borderRadius: 6 }}>Log In</button>
      </form>
      <hr style={{ margin: '24px 0' }} />
      <button onClick={handleDemo} style={{ width: '100%', padding: 10, background: 'transparent', border: '1px solid #000', borderRadius: 6 }}>Try Demo</button>
    </div>
  );
}
