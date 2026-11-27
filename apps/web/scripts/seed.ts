import { MongoClient } from 'mongodb';
import bcrypt from 'bcryptjs';

const uri = process.env.MONGO_URL || 'mongodb://localhost:27017';
const dbName = process.env.MONGO_DB || 'fleetpulse';

async function seed() {
  const client = new MongoClient(uri);
  await client.connect();
  const db = client.db(dbName);

  console.log('Seeding database...');

  // Clean up existing demo data
  await db.collection('users').deleteMany({ email: { $in: ['demo@fleetpulse.com', 'operator@fleetpulse.com', 'viewer@fleetpulse.com'] } });
  
  let org = await db.collection('orgs').findOne({ name: 'Demo Fleet' });
  if (!org) {
    const res = await db.collection('orgs').insertOne({ name: 'Demo Fleet', createdAt: new Date() });
    org = { _id: res.insertedId, name: 'Demo Fleet' };
  }

  const passwordHash = await bcrypt.hash('password123', 10);

  await db.collection('users').insertMany([
    { orgId: org._id.toString(), email: 'demo@fleetpulse.com', passwordHash, role: 'admin', createdAt: new Date() },
    { orgId: org._id.toString(), email: 'operator@fleetpulse.com', passwordHash, role: 'operator', createdAt: new Date() },
    { orgId: org._id.toString(), email: 'viewer@fleetpulse.com', passwordHash, role: 'viewer', createdAt: new Date() },
  ]);

  console.log('✅ Demo data seeded successfully.');
  console.log('Try Demo login: demo@fleetpulse.com / password123');
  await client.close();
}

seed().catch(console.error);
