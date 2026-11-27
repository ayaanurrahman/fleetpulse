import { describe, it, expect } from 'vitest';
import { getDeviceStatus } from './device-utils';

describe('getDeviceStatus', () => {
  it('returns offline if lastSeenAt is null', () => {
    expect(getDeviceStatus(null)).toBe('offline');
  });
  it('returns online if seen within 60s', () => {
    expect(getDeviceStatus(new Date())).toBe('online');
    expect(getDeviceStatus(new Date(Date.now() - 30_000))).toBe('online');
  });
  it('returns offline if seen > 60s ago', () => {
    expect(getDeviceStatus(new Date(Date.now() - 61_000))).toBe('offline');
  });
});
