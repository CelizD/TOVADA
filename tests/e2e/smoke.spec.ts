import { test, expect } from '@playwright/test';
test('foundation page', async ({ page }) => {
  await page.goto('/');
  await expect(
    page.getByRole('heading', { name: 'Gestión gastronómica integral' }),
  ).toBeVisible();
});
test('process health', async ({ request }) => {
  const r = await request.get('/api/v1/health');
  expect(r.ok()).toBeTruthy();
  expect(await r.json()).toEqual({
    status: 'ok',
    scope: 'process',
    phase: '01',
  });
});

test('theme and health controls', async ({ page }) => {
  await page.goto('/');
  await page.getByRole('button', { name: 'Tema oscuro' }).click();
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');
  await page.getByRole('button', { name: 'Consultar estado' }).click();
  await expect(page.getByRole('status')).toContainText(
    'Proceso web disponible',
  );
});

test('theme persists after reload', async ({ page }) => {
  await page.goto('/');
  await page.getByRole('button', { name: 'Tema oscuro' }).click();
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');
  await page.reload();
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');
});
test('mobile viewport has no horizontal overflow', async ({ page }) => {
  await page.setViewportSize({ width: 320, height: 640 });
  await page.goto('/');
  expect(
    await page.evaluate(
      () => document.documentElement.scrollWidth <= window.innerWidth,
    ),
  ).toBeTruthy();
});

test('keyboard access and language', async ({ page }) => {
  await page.goto('/');
  await expect(page.locator('html')).toHaveAttribute('lang', 'es-MX');
  await page.getByRole('button', { name: 'Tema oscuro' }).focus();
  await page.keyboard.press('Space');
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');
});
