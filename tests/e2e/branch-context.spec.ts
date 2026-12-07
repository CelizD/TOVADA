import { expect, test } from '@playwright/test';

const api = process.env.SUPABASE_URL;
const apikey = process.env.SUPABASE_PUBLISHABLE_KEY;

test('switches between authorized contexts and rechecks the saved selection', async ({
  page,
  request,
  context,
}) => {
  test.skip(!api || !apikey, 'Requires isolated Supabase');
  const suffix = crypto.randomUUID().slice(0, 12);
  const email = `rd0403-${suffix}@example.test`;
  const password = 'Tavora-Branch-Selection-2026!';

  async function signup(address: string) {
    const response = await request.post(`${api}/auth/v1/signup`, {
      headers: { apikey: apikey! },
      data: { email: address, password },
    });
    expect(response.status()).toBe(200);
    const { access_token } = (await response.json()) as {
      access_token: string;
    };
    return {
      apikey: apikey!,
      Authorization: `Bearer ${access_token}`,
      'Content-Profile': 'api',
    };
  }

  async function onboard(
    headers: Awaited<ReturnType<typeof signup>>,
    name: string,
  ) {
    const response = await request.post(`${api}/rest/v1/rpc/onboard_company`, {
      headers,
      data: {
        p_request_id: crypto.randomUUID(),
        p_name: `Café ${name}`,
        p_slug: `context-${name.toLowerCase()}-${suffix}`,
        p_branch_name: `Sucursal ${name}`,
        p_currency: 'MXN',
        p_timezone: 'America/Tijuana',
        p_cutoff: '04:00',
      },
    });
    expect(response.status()).toBe(200);
    return (await response.json()) as { tenantId: string; branchId: string };
  }

  const owner = await signup(email);
  const other = await signup(`rd0403-other-${suffix}@example.test`);
  const [first, second, privateContext] = await Promise.all([
    onboard(owner, 'Alfa'),
    onboard(owner, 'Bravo'),
    onboard(other, 'Privado'),
  ]);

  async function login() {
    await page.getByLabel('Correo', { exact: true }).fill(email);
    await page.getByLabel('Contraseña', { exact: true }).fill(password);
    await page.getByRole('button', { name: 'Entrar' }).click();
    await page.getByRole('link', { name: 'Elegir empresa y sucursal' }).click();
    await expect(page).toHaveURL(/\/contexto$/);
    await expect(
      page.getByRole('heading', { name: 'Empresa y sucursal' }),
    ).toBeVisible();
  }

  await page.goto('/contexto');
  await expect(
    page.getByRole('heading', { name: 'Iniciar sesión' }),
  ).toBeVisible();
  await login();

  const company = page.getByRole('combobox', { name: 'Empresa', exact: true });
  const branch = page.getByRole('combobox', { name: 'Sucursal', exact: true });
  const submit = page.getByRole('button', { name: 'Usar esta sucursal' });
  await expect(company.locator('option')).toHaveCount(3);
  await expect(company.locator('option', { hasText: 'Privado' })).toHaveCount(
    0,
  );
  await expect(branch).toBeDisabled();

  await company.selectOption(first.tenantId);
  await branch.selectOption(first.branchId);
  await submit.click();
  await expect(page.getByRole('status')).toHaveText(
    'Contexto activo: Café Alfa · Sucursal Alfa',
  );
  await page.reload();
  await expect(company).toHaveValue(first.tenantId);
  await expect(branch).toHaveValue(first.branchId);

  await company.selectOption(second.tenantId);
  await expect(branch).toHaveValue('');
  await expect(
    branch.locator('option', { hasText: 'Sucursal Alfa' }),
  ).toHaveCount(0);
  await branch.selectOption(second.branchId);
  await submit.click();
  await expect(page.getByRole('status')).toHaveText(
    'Contexto activo: Café Bravo · Sucursal Bravo',
  );
  await page
    .getByRole('link', { name: 'Abrir configuración de sucursal' })
    .click();
  await expect(
    page.getByRole('heading', { name: 'Café Bravo · Sucursal Bravo' }),
  ).toBeVisible();
  await expect(
    page.getByRole('heading', { name: 'Café Alfa · Sucursal Alfa' }),
  ).toHaveCount(0);

  const saved = (await context.cookies()).find(
    (cookie) => cookie.name === 'tavora-branch-context',
  );
  expect(saved?.httpOnly).toBe(true);
  if (!saved) throw Error('Expected a saved branch context');

  // Present the server with a selection that is no longer eligible.
  const stored = JSON.parse(decodeURIComponent(saved.value)) as {
    sessionId: string;
  };
  await context.addCookies([
    {
      ...saved,
      value: encodeURIComponent(
        JSON.stringify({ ...stored, ...privateContext }),
      ),
    },
  ]);
  await page.reload();
  await expect(page.getByRole('main').getByRole('alert')).toHaveText(
    'La sucursal anterior ya no está disponible. Elige otra.',
  );
  await expect(
    page.getByRole('heading', { name: /Sucursal (Privado|Alfa|Bravo)/ }),
  ).toHaveCount(0);

  await page.getByRole('link', { name: 'Volver a Mi cuenta' }).click();
  await page
    .getByRole('button', { name: 'Cerrar sesión', exact: true })
    .click();
  await login();
  await context.addCookies([saved]);
  await page.reload();
  await expect(page).toHaveURL(/\/contexto$/);
  await expect(company).toHaveValue('');
  await expect(page.getByRole('status')).toHaveCount(0);
});
