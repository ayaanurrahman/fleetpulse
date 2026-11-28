import { db } from './db.js';
import booleanPointInPolygon from '@turf/boolean-point-in-polygon';
import { point } from '@turf/helpers';
import { ObjectId } from 'mongodb';
import { io } from './socket.js';
import { AlertPayload, AlertType } from '@fleetpulse/shared';

const overspeedTimers = new Map<string, number>();
const geofenceStates = new Map<string, boolean>();
const alertedDevices = new Set<string>();

export async function evaluateTelemetry(orgId: string, deviceId: string, payload: { lat: number; lng: number; speed: number; voltage: number; ignition: boolean; timestamp: string }) {
  const rules = await db.collection('rules').find({ orgId }).toArray();
  const geofences = await db.collection('geofences').find({ orgId }).toArray();

  const now = Date.now();
  const timeStr = new Date().toISOString();
  const device = await db.collection('devices').findOne({ _id: new ObjectId(deviceId) });
  const deviceName = device ? device.name : 'Unknown Device';

  for (const rule of rules) {
    const type = rule.type as AlertType;
    
    if (type === 'overspeed') {
      const limit = rule.value || 80;
      const key = `${deviceId}:overspeed`;
      
      if (payload.speed > limit) {
        if (!overspeedTimers.has(deviceId)) {
          overspeedTimers.set(deviceId, now);
        } else if (now - (overspeedTimers.get(deviceId) || 0) > 10_000 && !alertedDevices.has(key)) {
          await triggerAlert(orgId, deviceId, deviceName, type, `Speed exceeded ${limit} km/h for 10s`, timeStr);
          alertedDevices.add(key);
        }
      } else {
        overspeedTimers.delete(deviceId);
        alertedDevices.delete(key);
      }
    }

    if (type === 'low_battery') {
      const limit = rule.value || 11.5;
      const key = `${deviceId}:low_battery`;
      if (payload.voltage < limit && payload.ignition) {
        if (!alertedDevices.has(key)) {
          await triggerAlert(orgId, deviceId, deviceName, type, `Battery low: ${payload.voltage.toFixed(1)} V`, timeStr);
          alertedDevices.add(key);
        }
      } else {
        alertedDevices.delete(key);
      }
    }
  }

  for (const geofence of geofences) {
    const key = `${deviceId}:${geofence._id}`;
    const pt = point([payload.lng, payload.lat]);
    const isInside = booleanPointInPolygon(pt, geofence.geometry as GeoJSON.Polygon);
    const wasInside = geofenceStates.get(key) || false;

    if (isInside && !wasInside) {
      await triggerAlert(orgId, deviceId, deviceName, 'geofence_enter', `Entered geofence: ${geofence.name}`, timeStr);
    } else if (!isInside && wasInside) {
      await triggerAlert(orgId, deviceId, deviceName, 'geofence_exit', `Exited geofence: ${geofence.name}`, timeStr);
    }
    geofenceStates.set(key, isInside);
  }
}

export function startOfflineCheck() {
  setInterval(async () => {
    const twoMinsAgo = new Date(Date.now() - 2 * 60 * 1000);
    const offlineDevices = await db.collection('devices').find({
      lastSeenAt: { $lt: twoMinsAgo, $exists: true },
    }).toArray();

    const timeStr = new Date().toISOString();
    for (const device of offlineDevices) {
      const key = `${device._id}:offline`;
      if (!alertedDevices.has(key)) {
        await triggerAlert(device.orgId, device._id.toString(), device.name, 'offline', 'Device went offline for >2 minutes', timeStr);
        alertedDevices.add(key);
      }
    }
  }, 10_000);
}

async function triggerAlert(orgId: string, deviceId: string, deviceName: string, type: AlertType, message: string, createdAt: string) {
  const alert: Omit<AlertPayload, '_id'> = {
    orgId, deviceId, deviceName, type, message, state: 'open', createdAt,
  };

  const res = await db.collection('alerts').insertOne(alert);
  const fullAlert = { ...alert, _id: res.insertedId.toString() };

  if (io) {
    io.to(`org:${orgId}`).emit('alert_created', fullAlert);
  }
}
