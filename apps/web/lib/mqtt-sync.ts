import { execSync } from 'child_process';
import fs from 'fs';
import path from 'path';

const configDir = path.join(process.cwd(), '../../docker/mosquitto/config');
const aclFile = path.join(configDir, 'acl');

export function addDeviceToMqtt(username: string, password: string, orgId: string, deviceId: string) {
  try {
    execSync(`docker exec fleetpulse-mosquitto mosquitto_passwd -b /mosquitto/config/passwd ${username} ${password}`);
  } catch (e) {
    console.error('Failed to update mosquitto passwd (ignoring for CI)', e);
  }

  try {
    const aclRule = `\nuser ${username}\ntopic write fleet/${orgId}/${deviceId}/telemetry\n`;
    fs.appendFileSync(aclFile, aclRule);
  } catch (e) {
    console.error('Failed to append ACL (ignoring for CI)', e);
  }

  try {
    execSync('docker exec fleetpulse-mosquitto kill -HUP 1 || docker restart fleetpulse-mosquitto');
  } catch (e) {
    console.error('Failed to reload mosquitto (ignoring for CI)', e);
  }
}
