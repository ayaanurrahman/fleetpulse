import { test, expect } from '@playwright/test';

test('home page renders the FleetPulse heading', async ({ page }) => {
  await page.goto('/');
  await expect(page.getByRole('heading', { name: 'FleetPulse' })).toBeVisible();
});
