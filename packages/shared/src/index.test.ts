import { describe, it, expect } from 'vitest';
import { telemetrySchema } from './index.js';

describe('telemetrySchema', () => {
  it('accepts a valid payload', () => {
    const payload = {
      orgId: 'org1',
      deviceId: 'device1',
      lat: 54.9,
      lng: 23.9,
      speed: 12,
      heading: 90,
      ignition: true,
      voltage: 12.6,
      timestamp: new Date().toISOString(),
    };
    expect(telemetrySchema.safeParse(payload).success).toBe(true);
  });

  it('rejects out-of-range latitude', () => {
    const payload = {
      orgId: 'org1',
      deviceId: 'device1',
      lat: 999,
      lng: 23.9,
      speed: 12,
      heading: 90,
      ignition: true,
      voltage: 12.6,
      timestamp: new Date().toISOString(),
    };
    expect(telemetrySchema.safeParse(payload).success).toBe(false);
  });
});
