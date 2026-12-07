import { expect, test } from '@playwright/test';

const api = process.env.SUPABASE_URL;
const apikey = process.env.SUPABASE_PUBLISHABLE_KEY;

test('company onboarding creates an isolated owner and is idempotent under concurrent retries', async ({
  page,
  request,
}) => {
  test.skip(!api || !apikey, 'Requires isolated Supabase');
  const password = 'Tavora-Onboarding-2026!';
  async function signup(email: string) {
    const response = await request.post(`${api}/auth/v1/signup`, {
      headers: { apikey: apikey! },
      data: { email, password },
    });
    expect(response.status()).toBe(200);
    return (await response.json()) as { access_token: string };
  }
  const suffix = crypto.randomUUID().slice(0, 12);
  const email = `rd0401-${suffix}@example.test`;
  const owner = await signup(email);
  const outsider = await signup(`rd0401-other-${suffix}@example.test`);

  const payload = {
    p_request_id: crypto.randomUUID(),
    p_name: 'Café de prueba',
    p_slug: `cafe-${suffix}`,
    p_branch_name: 'Sucursal de prueba',
    p_currency: 'MXN',
    p_timezone: 'America/Tijuana',
    p_cutoff: '04:00',
  };
  const headers = (token: string) => ({
    apikey: apikey!,
    Authorization: `Bearer ${token}`,
    'Content-Profile': 'api',
    'Accept-Profile': 'api',
  });
  function onboard(token: string, data: typeof payload) {
    return request.post(`${api}/rest/v1/rpc/onboard_company`, {
      headers: headers(token),
      data,
    });
  }
  const anonymous = await request.post(`${api}/rest/v1/rpc/onboard_company`, {
    headers: { apikey: apikey!, 'Content-Profile': 'api' },
    data: payload,
  });
  expect([401, 403, 404]).toContain(anonymous.status());
  const invalid = await onboard(owner.access_token, {
    ...payload,
    p_timezone: 'Invalid/Zone',
  });
  expect(invalid.status()).toBe(422);

  const [first, retry] = await Promise.all([
    onboard(owner.access_token, payload),
    onboard(owner.access_token, payload),
  ]);
  for (const response of [first, retry])
    expect(response.status(), await response.text()).toBe(200);
  const company = (await first.json()) as {
    tenantId: string;
    branchId: string;
  };
  expect(await retry.json()).toEqual(company);
  expect(
    (
      await onboard(owner.access_token, { ...payload, p_name: 'Otro nombre' })
    ).status(),
  ).toBe(409);
  expect((await onboard(outsider.access_token, payload)).status()).toBe(409);

  const branches = await request.get(
    `${api}/rest/v1/my_branches?tenant_id=eq.${company.tenantId}`,
    { headers: headers(owner.access_token) },
  );
  expect(await branches.json()).toEqual([
    expect.objectContaining({
      id: company.branchId,
      name: payload.p_branch_name,
      timezone: payload.p_timezone,
    }),
  ]);
  const roles = await request.post(`${api}/rest/v1/rpc/my_role_assignments`, {
    headers: headers(owner.access_token),
    data: { p_tenant_id: company.tenantId, p_branch_id: company.branchId },
  });
  expect(await roles.json()).toMatchObject({
    allowed: true,
    assignments: [{ code: 'owner' }],
  });
  for (const [view, filter] of [
    ['my_tenants', 'id'],
    ['my_branches', 'tenant_id'],
  ]) {
    const result = await request.get(
      `${api}/rest/v1/${view}?${filter}=eq.${company.tenantId}`,
      {
        headers: headers(outsider.access_token),
      },
    );
    expect(result.status()).toBe(200);
    expect(await result.json()).toEqual([]);
  }

  await page.goto('/onboarding');
  await expect(
    page.getByRole('heading', { name: 'Iniciar sesión' }),
  ).toBeVisible();
  await page.getByLabel('Correo', { exact: true }).fill(email);
  await page.getByLabel('Contraseña', { exact: true }).fill(password);
  await page.getByRole('button', { name: 'Entrar' }).click();
  await page.getByRole('link', { name: 'Dar de alta una empresa' }).click();
  await page.getByLabel('Nombre de la empresa').fill('Café de navegador');
  await page.getByLabel('Identificador de la empresa').fill(`ui-${suffix}`);
  await page
    .getByLabel('Nombre de la primera sucursal')
    .fill('Sucursal de navegador');
  await page.getByLabel('Moneda base').selectOption('MXN');
  await page.getByLabel('Zona horaria').fill('America/Tijuana');
  await page.getByLabel('Hora local de corte operativo').fill('04:00');
  await page
    .getByRole('button', { name: 'Crear empresa', exact: true })
    .click();
  await expect(page.getByRole('status')).toHaveText(
    'Empresa y sucursal creadas correctamente.',
  );
});

test('branch settings persist and reject stale or cross-company changes', async ({
  page,
  request,
}) => {
  test.skip(!api || !apikey, 'Requires isolated Supabase');
  const suffix = crypto.randomUUID().slice(0, 12);
  const email = `rd0402-${suffix}@example.test`;
  const password = 'Tavora-Operating-Settings-2026!';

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
      'Accept-Profile': 'api',
    };
  }

  const owner = await signup(email);
  const outsider = await signup(`rd0402-other-${suffix}@example.test`);
  const initial = await request.post(`${api}/rest/v1/rpc/onboard_company`, {
    headers: owner,
    data: {
      p_request_id: crypto.randomUUID(),
      p_name: 'Café de configuración',
      p_slug: `settings-${suffix}`,
      p_branch_name: 'Sucursal de configuración',
      p_currency: 'MXN',
      p_timezone: 'America/Tijuana',
      p_cutoff: '04:00',
    },
  });
  expect(initial.status()).toBe(200);
  const { tenantId, branchId } = (await initial.json()) as {
    tenantId: string;
    branchId: string;
  };

  const patch = {
    p_tenant_id: tenantId,
    p_branch_id: branchId,
    p_expected_version: '1',
    p_currency: 'USD',
    p_timezone: 'America/Mexico_City',
    p_cutoff: '05:00',
  };
  const rpc = `${api}/rest/v1/rpc/update_branch_operating_settings`;
  const view = `${api}/rest/v1/my_branch_operating_settings?id=eq.${branchId}`;

  const denied = await request.post(rpc, { headers: outsider, data: patch });
  expect(denied.status()).toBe(403);
  const hidden = await request.get(view, { headers: outsider });
  expect(hidden.status()).toBe(200);
  expect(await hidden.json()).toEqual([]);
  expect(
    (
      await request.post(rpc, {
        headers: owner,
        data: { ...patch, p_timezone: 'Invalid/Zone' },
      })
    ).status(),
  ).toBe(422);

  await page.goto('/settings/branches');
  await expect(
    page.getByRole('heading', { name: 'Iniciar sesión' }),
  ).toBeVisible();
  await page.getByLabel('Correo', { exact: true }).fill(email);
  await page.getByLabel('Contraseña', { exact: true }).fill(password);
  await page.getByRole('button', { name: 'Entrar' }).click();
  await page.getByRole('link', { name: 'Configuración de sucursales' }).click();

  await expect(page.getByLabel('Moneda de operación')).toHaveValue('MXN');
  await page.getByLabel('Moneda de operación').selectOption('USD');
  await page.getByLabel('Zona horaria IANA').fill('America/Mexico_City');
  await page.getByLabel('Hora local de corte operativo').fill('05:00');
  await page.getByRole('button', { name: 'Guardar configuración' }).click();
  await expect(page.getByRole('status')).toHaveText('Configuración guardada.');

  const stale = await request.post(rpc, { headers: owner, data: patch });
  expect(stale.status()).toBe(409);
  const saved = await request.get(view, { headers: owner });
  expect(saved.status()).toBe(200);
  expect(await saved.json()).toEqual([
    expect.objectContaining({
      id: branchId,
      currency: 'USD',
      timezone: 'America/Mexico_City',
      cutoff: '05:00',
      version: '2',
      operating_date: expect.stringMatching(/^\d{4}-\d{2}-\d{2}$/),
    }),
  ]);
  await page.reload();
  await expect(page.getByLabel('Moneda de operación')).toHaveValue('USD');
  await expect(page.getByLabel('Zona horaria IANA')).toHaveValue(
    'America/Mexico_City',
  );
  await expect(page.getByLabel('Hora local de corte operativo')).toHaveValue(
    '05:00',
  );
});
