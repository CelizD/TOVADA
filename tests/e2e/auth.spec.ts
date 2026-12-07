import { createHmac } from 'node:crypto';
import { expect, test } from '@playwright/test';

const api = process.env.SUPABASE_URL;
const apikey = process.env.SUPABASE_PUBLISHABLE_KEY;
const mailpit = process.env.TAVORA_MAILPIT_URL;

function totp(secret: string) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  const bits = [...secret.toUpperCase().replace(/=+$/, '')]
    .map((char) => alphabet.indexOf(char).toString(2).padStart(5, '0'))
    .join('');
  const key = Buffer.from(
    (bits.match(/.{8}/g) ?? []).map((byte) => parseInt(byte, 2)),
  );
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(Math.floor(Date.now() / 30_000)));
  const digest = createHmac('sha1', key).update(counter).digest();
  const offset = digest[digest.length - 1] & 15;
  return String(
    (digest.readUInt32BE(offset) & 0x7fffffff) % 1_000_000,
  ).padStart(6, '0');
}

test('TOTP enrollment, step-up and global session revocation', async ({
  page,
  request,
}) => {
  test.skip(!api || !apikey, 'Requires isolated Supabase');
  const email = `rd0303-${crypto.randomUUID()}@example.test`;
  const password = 'Tavora-Factor-2026!';
  const signup = await request.post(`${api}/auth/v1/signup`, {
    headers: { apikey: apikey! },
    data: { email, password },
  });
  expect(signup.status()).toBe(200);
  async function isActive(otherSession: string) {
    const response = await request.post(
      `${api}/rest/v1/rpc/current_session_active`,
      {
        headers: {
          apikey: apikey!,
          Authorization: `Bearer ${otherSession}`,
          'Content-Profile': 'api',
        },
        data: {},
      },
    );
    expect(response.status()).toBe(200);
    return response.json();
  }

  async function login() {
    await page.getByLabel('Correo', { exact: true }).fill(email);
    await page.getByLabel('Contraseña', { exact: true }).fill(password);
    await page.getByRole('button', { name: 'Entrar' }).click();
  }

  await page.goto('/auth');
  await login();
  await page.getByRole('button', { name: 'Configurar autenticador' }).click();
  const setupKey = page.locator('[aria-label="Clave de configuración"]');
  await expect(setupKey).toBeVisible();
  const secret = await setupKey.innerText();
  await page.getByLabel('Código del autenticador').fill(totp(secret));
  await page.getByRole('button', { name: 'Verificar código' }).click();
  await expect(
    page.getByText('Autenticación de dos factores activa.'),
  ).toBeVisible();

  const passwordSession = await request.post(
    `${api}/auth/v1/token?grant_type=password`,
    {
      headers: { apikey: apikey! },
      data: { email, password },
    },
  );
  expect(passwordSession.status()).toBe(200);
  const { access_token: otherSession } = (await passwordSession.json()) as {
    access_token: string;
  };

  // A separate password-only session must request a second factor.
  const second = await page.context().browser()!.newContext();
  try {
    const other = await second.newPage();
    await other.goto(new URL('/auth', page.url()).href);
    await other.getByLabel('Correo', { exact: true }).fill(email);
    await other.getByLabel('Contraseña', { exact: true }).fill(password);
    await other.getByRole('button', { name: 'Entrar' }).click();
    await expect(
      other.getByRole('heading', { name: 'Verificar segundo factor' }),
    ).toBeVisible();
    expect(await isActive(otherSession)).toBe(true);
    await page
      .getByRole('button', { name: 'Cerrar todas mis sesiones' })
      .click();
    await expect(page.getByRole('status')).toHaveText(
      'Se cerraron todas tus sesiones.',
    );
    expect(await isActive(otherSession)).toBe(false);
    await other.reload();
    await expect(
      other.getByRole('heading', { name: 'Iniciar sesión' }),
    ).toBeVisible();
  } finally {
    await second.close();
  }
});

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
