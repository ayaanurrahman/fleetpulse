export default function Home() {
  return (
    <main style={{ padding: 32 }}>
      <h1 style={{ margin: 0 }}>FleetPulse</h1>
      <p style={{ color: '#555' }}>
        Phase 0 skeleton. Live map arrives in Phase 6.
      </p>
      <ul style={{ color: '#777', lineHeight: 1.8 }}>
        <li>Mongo Express → <code>http://localhost:8081</code></li>
        <li>MQTT broker → <code>mqtt://localhost:1883</code></li>
        <li>API / DB → <code>mongodb://localhost:27017</code></li>
      </ul>
    </main>
  );
}
