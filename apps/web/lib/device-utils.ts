export function getDeviceStatus(lastSeenAt: string | Date | null | undefined): 'online' | 'offline' {
  if (!lastSeenAt) return 'offline';
  const lastSeen = new Date(lastSeenAt).getTime();
  const now = Date.now();
  // Online if seen in the last 60 seconds
  return (now - lastSeen) <= 60_000 ? 'online' : 'offline';
}
