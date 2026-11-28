# FleetPulse

Real-time IoT fleet dashboard built with Next.js 15/16, MapLibre GL, MQTT, and MongoDB Time-Series.

## Live Demo
**URL:** `https://your-deployed-url.com`  
**Login:** Click "Try Demo" on the login page.

## Architecture
```text
[Device Simulator] 
       │ (MQTT: fleet/{orgId}/{deviceId}/telemetry)
       ▼
[Mosquitto Broker] 
       │ (Authenticated via ACL)
       ▼
[Node.js Ingest Service] 
       ├─► Zod Validation
       ├─► Socket.io (Real-time UI updates)
       ├─► Rules Engine (Geofence, Overspeed, Offline)
       └─► MongoDB (Batched Time-Series writes every 250ms)
       ▼
[Next.js Web App] (MapLibre + Recharts)
