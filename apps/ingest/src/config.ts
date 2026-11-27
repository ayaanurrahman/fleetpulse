import { z } from 'zod';

const schema = z.object({
  MQTT_URL: z.string().default('mqtt://localhost:1883'),
  MONGO_URL: z.string().default('mongodb://localhost:27017'),
  MONGO_DB: z.string().default('fleetpulse'),
});

export const config = schema.parse(process.env);
