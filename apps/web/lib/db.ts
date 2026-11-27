import { MongoClient } from 'mongodb';

const uri = process.env.MONGO_URL || 'mongodb://localhost:27017';
const dbName = process.env.MONGO_DB || 'fleetpulse';

if (!uri) throw new Error('Missing MONGO_URL');

// Prevent multiple connections in Next.js hot-reload
const globalForMongo = global as unknown as { _mongoClient?: MongoClient };
export const client = globalForMongo._mongoClient ?? new MongoClient(uri);

if (process.env.NODE_ENV !== 'production') globalForMongo._mongoClient = client;

export const db = client.db(dbName);
