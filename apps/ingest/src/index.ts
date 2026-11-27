import 'dotenv/config';
import { initDb } from './db.js';
import { startIngest } from './mqtt.js';
import { startMetricsServer } from './metrics.js';

async function main() {
  await initDb();
  const { getMetrics } = startIngest();
  startMetricsServer(getMetrics);
}

main().catch(console.error);
