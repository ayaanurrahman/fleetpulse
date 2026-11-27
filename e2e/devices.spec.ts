import { test, expect } from '@playwright/test';

test('Can create and list a device', async ({ page }) => {
  // 1. Log in
  await page.goto('/login');
  await page.getByRole('button', { name: 'Try Demo' }).click();
  await page.waitForURL('**/dashboard');

  // 2. Go to devices
  await page.getByRole('link', { name: 'Devices' }).click();
  await expect(page.getByRole('heading', { name: 'Devices' })).toBeVisible();

  // 3. Add device
  await page.getByRole('button', { name: '+ Add Device' }).click();
  await page.getByPlaceholder('Device Name (e.g. Truck 1)').fill('Playwright Truck');
  await page.getByPlaceholder('IMEI (e.g. 123456789)').fill('999888777');
  await page.getByRole('button', { name: 'Create' }).click();

  // 4. Verify credentials modal appears
  await expect(page.getByText('Device Created!')).toBeVisible();
  await page.getByRole('button', { name: "I've saved them" }).click();

  // 5. Verify device is in table
  await expect(page.getByRole('cell', { name: 'Playwright Truck' })).toBeVisible();
  await expect(page.getByRole('cell', { name: '999888777' })).toBeVisible();
});
