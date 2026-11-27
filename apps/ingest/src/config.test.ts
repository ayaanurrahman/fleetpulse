import { describe, it, expect } from 'vitest';
import { config } from './config.js';

describe('config', () => {
  it('falls back to dev defaults', () => {
    expect(config.MONGO_DB).toBeDefined();
    expect(config.MQTT_URL.startsWith('mqtt://')).toBe(true);
  });
});
