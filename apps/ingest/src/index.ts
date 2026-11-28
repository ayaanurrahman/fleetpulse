import 'dotenv/config';
import { initDb } from './db.js';
import { startIngest } from './mqtt.js';
import { startMetricsServer } from './metrics.js';
import { startSocketServer } from './socket.js';
import { startOfflineCheck } from './rules-engine.js';
import { startTeltonikaListener } from './teltonika.js';

async function main() {
  await initDb();
  startSocketServer();
  startOfflineCheck();
  startTeltonikaListener(5027);
  
  const { getMetrics } = startIngest();
  startMetricsServer(getMetrics);
}

main().catch(console.error);
