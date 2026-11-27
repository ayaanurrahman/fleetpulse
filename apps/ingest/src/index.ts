import { config } from './config.js';

console.log('[ingest] starting with', {
  mqtt: config.MQTT_URL,
  mongo: `${config.MONGO_URL}/${config.MONGO_DB}`,
});

// Phase 3: MQTT subscribe → Zod validate → batched Mongo writes → rules engine.
