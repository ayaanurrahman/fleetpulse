import Link from 'next/link';

export default function Home() {
  return (
    <div>
      <h1>Welcome to FleetPulse</h1>
      <p>Phase 1: Auth & Organisations is complete.</p>
      <div style={{ marginTop: 20, display: 'flex', gap: 16 }}>
        <Link href="/login" style={{ padding: '10px 20px', background: '#000', color: '#fff', textDecoration: 'none', borderRadius: 6 }}>Log In</Link>
      </div>
    </div>
  );
}
