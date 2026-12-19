import { expect, test } from '@playwright/test';

const api = process.env.SUPABASE_URL;
const apikey = process.env.SUPABASE_PUBLISHABLE_KEY;
const enabled = process.env.TAVORA_SIGNUP_ENABLED === 'true';

test('signup is closed unless explicitly enabled', async ({ page }) => {
  test.skip(enabled, 'Signup is enabled in this run');
  await page.goto('/auth');
  await expect(page.getByRole('link', { name: 'Crear cuenta' })).toHaveCount(0);
  await page.goto('/auth/registro');
  await expect(
    page.getByRole('heading', { name: 'Crear cuenta' }),
  ).toBeVisible();
  await expect(page.getByLabel('Correo', { exact: true })).toHaveCount(0);
  await expect(page.getByText('Pide a quien administra')).toBeVisible();
});

test('signup validates input, answers the same for any email and never opens a session', async ({
  page,
}) => {
  test.skip(
    !enabled || !api || !apikey,
    'Requires signup and isolated Supabase',
  );
  const email = `signup-${crypto.randomUUID()}@example.test`;
  const password = 'Tavora-Registro-2026!';

  async function register(address: string, secret: string, again: string) {
    await page.goto('/auth');
    await page.getByRole('link', { name: 'Crear cuenta' }).click();
    await expect(page).toHaveURL(/\/auth\/registro$/);
    await expect(
      page.getByRole('heading', { name: 'Crear cuenta' }),
    ).toBeVisible();
    await page.getByLabel('Correo', { exact: true }).fill(address);
    await page.getByLabel('Contraseña (mínimo 12 caracteres)').fill(secret);
    await page.getByLabel('Confirmar contraseña').fill(again);
    await page.getByRole('button', { name: 'Crear cuenta' }).click();
  }

  await register(email, password, `${password}x`);
  await expect(page.getByRole('status')).toContainText('Revisa el correo');

  await register(email, password, password);
  const requested = 'Si el correo es válido, recibirás un enlace';
  await expect(page.getByRole('status')).toContainText(requested);
  // El verificador PKCE del enlace de confirmación sí se guarda; una sesión no.
  expect(
    (await page.context().cookies()).some(({ name }) =>
      /^tavora-(session|recovery)(\.\d+)?$/.test(name),
    ),
  ).toBe(false);

  // Repetir el correo no cambia la respuesta ni revela que ya existe.
  await register(email, password, password);
  await expect(page.getByRole('status')).toContainText(requested);

  // En el stack aislado no se exige confirmación: la cuenta creada entra.
  await page.goto('/auth');
  await page.getByLabel('Correo', { exact: true }).fill(email);
  await page.getByLabel('Contraseña', { exact: true }).fill(password);
  await page.getByRole('button', { name: 'Entrar' }).click();
  await expect(
    page.getByRole('heading', { name: 'Sesión activa' }),
  ).toBeVisible();
});
