import 'dotenv/config';
import { initDb } from './db.js';
import { startIngest } from './mqtt.js';
import { startMetricsServer } from './metrics.js';
import { startSocketServer } from './socket.js';

async function main() {
  await initDb();
  startSocketServer();
  
  const { getMetrics } = startIngest();
  startMetricsServer(getMetrics);
}

main().catch(console.error);
