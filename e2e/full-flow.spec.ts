import { test, expect } from '@playwright/test';

test('Full flow: Login -> Map loads -> Alerts appear', async ({ page }) => {
  // 1. Login
  await page.goto('/login');
  await page.getByRole('button', { name: 'Try Demo' }).click();
  await expect(page).toHaveURL(/.*dashboard/);

  // 2. Check the Map loads (use .first() to bypass React Strict Mode duplicate canvas)
  const mapCanvas = page.locator('.maplibregl-canvas').first();
  await expect(mapCanvas).toBeVisible({ timeout: 10000 });

  // 3. Check for the Live Overview Cards
  await expect(page.getByText('Online')).toBeVisible();
  await expect(page.getByText('Avg Speed')).toBeVisible();

  // 4. Navigate to Alerts to verify the feed renders
  await page.getByRole('link', { name: 'Alerts' }).click();
  await expect(page.getByRole('heading', { name: 'Alerts' })).toBeVisible();
});
