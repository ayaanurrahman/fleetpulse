import { describe, it, expect } from 'vitest';
import { hashPassword, verifyPassword, signAccessToken, verifyAccessToken } from './auth';

describe('Auth Utilities', () => {
  it('hashes and verifies passwords', async () => {
    const hash = await hashPassword('password123');
    expect(await verifyPassword('password123', hash)).toBe(true);
    expect(await verifyPassword('wrong', hash)).toBe(false);
  });

  it('signs and verifies access tokens', async () => {
    const payload = { sub: '123', orgId: 'org1', role: 'admin' as const };
    const token = await signAccessToken(payload);
    const verified = await verifyAccessToken(token);
    expect(verified?.sub).toBe('123');
    expect(verified?.role).toBe('admin');
  });
});
