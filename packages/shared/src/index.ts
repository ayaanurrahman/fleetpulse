import { z } from 'zod';

export const telemetrySchema = z.object({
  orgId: z.string(),
  deviceId: z.string(),
  lat: z.number().min(-90).max(90),
  lng: z.number().min(-180).max(180),
  speed: z.number().nonnegative(),
  heading: z.number().min(0).max(360),
  ignition: z.boolean(),
  voltage: z.number().nonnegative(),
  timestamp: z.string().datetime(),
});

export type Telemetry = z.infer<typeof telemetrySchema>;

export type AlertType = 'overspeed' | 'low_battery' | 'offline' | 'geofence_enter' | 'geofence_exit';

export interface AlertPayload {
  _id: string;
  orgId: string;
  deviceId: string;
  deviceName: string;
  type: AlertType;
  message: string;
  state: 'open' | 'acked';
  createdAt: string;
  ackedBy?: string;
}
