'use client';
import { useEffect, useState } from 'react';

export function MeFetcher() {
  const [data, setData] = useState<Record<string, unknown> | null>(null);
  
  useEffect(() => {
    fetch('/api/auth/me')
      .then(r => r.json())
      .then((d) => setData(d));
  }, []);

  return <pre style={{ fontSize: 12 }}>{data ? JSON.stringify(data, null, 2) : 'Loading...'}</pre>;
}
