import { NextResponse } from 'next/server';
import { z } from 'zod';
import { db } from '@/lib/db';
import { withAuth } from '@/lib/api-wrapper';
import { ObjectId } from 'mongodb';
import crypto from 'crypto';
import { addDeviceToMqtt } from '@/lib/mqtt-sync';
import { getDeviceStatus } from '@/lib/device-utils';

const createDeviceSchema = z.object({
  name: z.string().min(2),
  imeiLikeId: z.string().min(5),
});

export const GET = withAuth(['admin', 'operator', 'viewer'], async (req, user) => {
  const devices = await db.collection('devices').find({ orgId: user.orgId }).toArray();
  const parsed = devices.map(d => ({
    ...d,
    _id: d._id.toString(),
    status: getDeviceStatus(d.lastSeenAt),
  }));
  return NextResponse.json(parsed);
});

export const POST = withAuth(['admin'], async (req, user) => {
  try {
    const body = await req.json();
    const { name, imeiLikeId } = createDeviceSchema.parse(body);

    const deviceId = new ObjectId();
    const mqttUsername = `dev_${deviceId.toString().slice(-6)}`;
    const mqttPassword = crypto.randomBytes(8).toString('hex');

    const newDevice = {
      _id: deviceId,
      orgId: user.orgId,
      name,
      imeiLikeId,
      mqttUsername,
      mqttPassword,
      lastSeenAt: null,
      createdAt: new Date(),
    };

    await db.collection('devices').insertOne(newDevice);
    addDeviceToMqtt(mqttUsername, mqttPassword, user.orgId, deviceId.toString());

    // Broadcast to other browser windows
    fetch('http://localhost:9091/api/broadcast', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        room: `org:${user.orgId}`,
        event: 'device_created',
        payload: { ...newDevice, _id: deviceId.toString(), status: 'offline' }
      })
    }).catch(console.error);

    return NextResponse.json({
      success: true,
      device: { id: deviceId.toString(), name, imeiLikeId, mqttUsername, mqttPassword }
    });
  } catch {
    return NextResponse.json({ error: 'Invalid payload or duplicate IMEI' }, { status: 400 });
  }
});
