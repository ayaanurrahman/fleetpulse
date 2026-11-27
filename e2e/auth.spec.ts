import { test, expect } from '@playwright/test';

test('Try Demo login grants access to dashboard', async ({ page }) => {
  await page.goto('/login');
  await page.getByRole('button', { name: 'Try Demo' }).click();
  
  // Should redirect to dashboard
  await expect(page).toHaveURL(/.*dashboard/);
  await expect(page.getByRole('heading', { name: 'Dashboard' })).toBeVisible();
  
  // Check role enforcement output
  await expect(page.getByText('admin')).toBeVisible();
});
