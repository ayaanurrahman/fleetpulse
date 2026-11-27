import { execSync } from 'child_process';
import fs from 'fs';
import path from 'path';

const configDir = path.join(process.cwd(), '../../docker/mosquitto/config');
const passwdFile = path.join(configDir, 'passwd');
const aclFile = path.join(configDir, 'acl');

export function addDeviceToMqtt(username: string, password: string, orgId: string, deviceId: string) {
  // 1. Generate hash and append to passwd file using the mosquitto container
  // Note: We use docker exec so the hash format perfectly matches Mosquitto's expectations
  try {
    execSync(`docker exec fleetpulse-mosquitto mosquitto_passwd -b /mosquitto/config/passwd ${username} ${password}`);
  } catch (e) {
    console.error('Failed to update mosquitto passwd', e);
  }

  // 2. Append ACL rule
  const aclRule = `\nuser ${username}\ntopic write fleet/${orgId}/${deviceId}/telemetry\n`;
  fs.appendFileSync(aclFile, aclRule);

  // 3. Reload Mosquitto to pick up new files
  try {
    execSync('docker exec fleetpulse-mosquitto kill -HUP 1 || docker restart fleetpulse-mosquitto');
  } catch (e) {
    console.error('Failed to reload mosquitto', e);
  }
}
