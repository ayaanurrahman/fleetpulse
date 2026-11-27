import { MongoClient } from 'mongodb';

const uri = process.env.MONGO_URL || 'mongodb://localhost:27017';
const dbName = process.env.MONGO_DB || 'fleetpulse';

export const client = new MongoClient(uri);
export const db = client.db(dbName);

export async function initDb() {
  await client.connect();
  const collections = await db.listCollections({ name: 'telemetry' }).toArray();
  if (collections.length === 0) {
    await db.createCollection('telemetry', {
      timeseries: {
        timeField: 'timestamp',
        metaField: 'meta',
        granularity: 'seconds',
      },
    });
    console.log('[db] Created time-series telemetry collection');
  }
}
