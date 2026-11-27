import { z } from 'zod';

/**
 * Phase 0 placeholder: the shape ingest will validate against.
 * Extended in Phase 3 with deviceId, orgId, etc.
 */
export const telemetrySchema = z.object({
  lat: z.number().min(-90).max(90),
  lng: z.number().min(-180).max(180),
  speed: z.number().nonnegative(),
  heading: z.number().min(0).max(360),
  ignition: z.boolean(),
  voltage: z.number().nonnegative(),
  timestamp: z.string().datetime(),
});

export type Telemetry = z.infer<typeof telemetrySchema>;
