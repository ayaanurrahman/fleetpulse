import { NextRequest, NextResponse } from 'next/server';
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

// List devices
export const GET = withAuth(['admin', 'operator', 'viewer'], async (req, user) => {
  const devices = await db.collection('devices').find({ orgId: user.orgId }).toArray();
  const parsed = devices.map(d => ({
    ...d,
    _id: d._id.toString(),
    status: getDeviceStatus(d.lastSeenAt),
  }));
  return NextResponse.json(parsed);
});

// Create device
export const POST = withAuth(['admin'], async (req, user) => {
  try {
    const body = await req.json();
    const { name, imeiLikeId } = createDeviceSchema.parse(body);

    const deviceId = new ObjectId();
    const mqttUsername = `dev_${deviceId.toString().slice(-6)}`;
    const mqttPassword = crypto.randomBytes(8).toString('hex');

    await db.collection('devices').insertOne({
      _id: deviceId,
      orgId: user.orgId,
      name,
      imeiLikeId,
      mqttUsername,
      mqttPassword,
      lastSeenAt: null,
      createdAt: new Date(),
    });

    // Register with Mosquitto
    addDeviceToMqtt(mqttUsername, mqttPassword, user.orgId, deviceId.toString());

    return NextResponse.json({
      success: true,
      device: { id: deviceId.toString(), name, imeiLikeId, mqttUsername, mqttPassword }
    });
  } catch {
    return NextResponse.json({ error: 'Invalid payload or duplicate IMEI' }, { status: 400 });
  }
});
