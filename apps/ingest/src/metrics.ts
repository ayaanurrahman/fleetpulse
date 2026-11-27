import http from 'http';

export function startMetricsServer(getStats: () => { processedCount: number, latencies: number[] }) {
  const server = http.createServer((req, res) => {
    if (req.url === '/metrics') {
      const stats = getStats();
      const sorted = [...stats.latencies].sort((a, b) => a - b);
      const p95 = sorted[Math.floor(sorted.length * 0.95)] || 0;

      res.writeHead(200, { 'Content-Type': 'text/plain' });
      res.end(`# HELP fleetpulse_ingest_messages_total Total messages processed
# TYPE fleetpulse_ingest_messages_total counter
fleetpulse_ingest_messages_total ${stats.processedCount}
# HELP fleetpulse_ingest_latency_p95_ms P95 handling latency in ms
# TYPE fleetpulse_ingest_latency_p95_ms gauge
fleetpulse_ingest_latency_p95_ms ${p95.toFixed(2)}
`);
    } else {
      res.writeHead(404).end();
    }
  });

  server.listen(9090, () => {
    console.log('[metrics] Server running on http://localhost:9090/metrics');
  });
}
