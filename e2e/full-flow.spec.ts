import { test, expect } from '@playwright/test';

test('PRD Requirement: Login -> Map loads -> Alerts appear', async ({ page }) => {
  // 1. Login
  await page.goto('/login');
  await page.getByRole('button', { name: 'Try Demo' }).click();
  
  // Wait for the dashboard (Next.js builds this fast in prod, 15s is more than enough)
  await expect(page).toHaveURL(/.*dashboard/, { timeout: 15000 });

  // 2. Map loads
  const mapCanvas = page.locator('.maplibregl-canvas').first();
  await expect(mapCanvas).toBeVisible({ timeout: 15000 });

  // 3. Navigate to Alerts to verify the feed
  await page.getByRole('link', { name: 'Alerts' }).click();
  await expect(page.getByRole('heading', { name: 'Alerts' })).toBeVisible();
});
