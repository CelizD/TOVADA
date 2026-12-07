import { expect, test } from '@playwright/test';

const api = process.env.SUPABASE_URL;
const apikey = process.env.SUPABASE_PUBLISHABLE_KEY;
const mailpit = process.env.TAVORA_MAILPIT_URL;

test('verified login, persistent session, logout and one-time password recovery', async ({
  page,
  request,
}) => {
  test.skip(
    !api || !apikey || !mailpit,
    'Requires isolated Supabase and Mailpit',
  );
  const email = `rd0301-${crypto.randomUUID()}@example.test`;
  const oldPassword = 'Tavora-Initial-2026!';
  const newPassword = 'Tavora-Recovered-2026!';
  const signup = await request.post(`${api}/auth/v1/signup`, {
    headers: { apikey: apikey! },
    data: { email, password: oldPassword },
  });
  expect(signup.status()).toBe(200);

  async function login(password: string) {
    await page.getByLabel('Correo', { exact: true }).fill(email);
    await page.getByLabel('Contraseña', { exact: true }).fill(password);
    await page.getByRole('button', { name: 'Entrar' }).click();
  }

  await page.goto('/auth');
  await login('invalid password');
  await expect(page.getByRole('status')).toHaveText(
    'No se pudo iniciar sesión con esos datos.',
  );
  await login(oldPassword);
  await expect(
    page.getByRole('heading', { name: 'Sesión activa' }),
  ).toBeVisible();
  const sessionCookies = (await page.context().cookies()).filter(({ name }) =>
    name.startsWith('tavora-session'),
  );
  expect(sessionCookies.length).toBeGreaterThan(0);
  expect(
    sessionCookies.every(
      ({ httpOnly, sameSite }) => httpOnly && sameSite === 'Lax',
    ),
  ).toBe(true);
  await page.reload();
  await expect(page.getByText(email)).toBeVisible();
  await page.getByRole('button', { name: 'Cerrar sesión' }).click();
  await expect(
    page.getByRole('heading', { name: 'Iniciar sesión' }),
  ).toBeVisible();
  expect(
    (await page.context().cookies()).some(({ name }) =>
      name.startsWith('tavora-session'),
    ),
  ).toBe(false);

  await page.getByLabel('Correo de recuperación').fill(email);
  await page.getByRole('button', { name: 'Enviar enlace' }).click();
  await expect(page.getByRole('status')).toContainText('Si existe una cuenta');

  let messageId: string | undefined;
  await expect
    .poll(async () => {
      const response = await request.get(`${mailpit}/api/v1/search`, {
        params: { query: `to:${email}` },
      });
      const data = (await response.json()) as { messages?: { ID: string }[] };
      messageId = data.messages?.[0]?.ID;
      return Boolean(messageId);
    })
    .toBe(true);
  const response = await request.get(`${mailpit}/api/v1/message/${messageId}`);
  const mail = (await response.json()) as { Text?: string; HTML?: string };
  const content = (mail.Text || mail.HTML || '').replaceAll('&amp;', '&');
  const link = content.match(
    /https?:\/\/[^\s)<>"']+\/auth\/v1\/verify\?[^\s)<>"']+/,
  )?.[0];
  if (!link)
    throw new Error('El correo de recuperación no incluye el enlace esperado');

  await page.goto(link);
  await expect(
    page.getByRole('heading', { name: 'Restablecer contraseña' }),
  ).toBeVisible();
  await page.getByLabel('Nueva contraseña').fill(newPassword);
  await page.getByLabel('Confirmar contraseña').fill(newPassword);
  await page.getByRole('button', { name: 'Actualizar contraseña' }).click();
  await expect(page.getByRole('status')).toContainText(
    'Contraseña actualizada. Inicia sesión',
  );
  await login(oldPassword);
  await expect(page.getByRole('status')).toContainText(
    'No se pudo iniciar sesión',
  );
  await login(newPassword);
  await expect(
    page.getByRole('heading', { name: 'Sesión activa' }),
  ).toBeVisible();
  await page.goto(link);
  await expect(
    page.getByRole('heading', { name: 'Restablecer contraseña' }),
  ).toHaveCount(0);
});
