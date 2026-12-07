import { expect, test } from '@playwright/test';

const api = process.env.SUPABASE_URL;
const apikey = process.env.SUPABASE_PUBLISHABLE_KEY;

test('quotes a published variant and retrieves a saved POS draft', async ({
  page,
  request,
}) => {
  test.skip(!api || !apikey, 'Requires isolated Supabase');
  test.setTimeout(120_000);
  const suffix = crypto.randomUUID().slice(0, 12);
  const email = `pos-quote-${suffix}@example.test`;
  const password = 'Tavora-Pos-Draft-2026!';
  const signup = await request.post(`${api}/auth/v1/signup`, {
    headers: { apikey: apikey! },
    data: { email, password },
  });
  expect(signup.status()).toBe(200);
  const auth = (await signup.json()) as { access_token: string };
  async function call(command: string, data: Record<string, unknown>) {
    return request.post(`${api}/rest/v1/rpc/${command}`, {
      headers: {
        apikey: apikey!,
        Authorization: `Bearer ${auth.access_token}`,
        'Content-Profile': 'api',
      },
      data,
    });
  }
  async function rpc(command: string, data: Record<string, unknown>) {
    const response = await call(command, data);
    expect(response.status(), await response.text()).toBe(200);
    return (await response.json()) as unknown;
  }
  const company = (await rpc('onboard_company', {
    p_request_id: crypto.randomUUID(),
    p_name: 'Café POS',
    p_slug: `pos-quote-${suffix}`,
    p_branch_name: 'Centro',
    p_currency: 'MXN',
    p_timezone: 'America/Tijuana',
    p_cutoff: '04:00',
  })) as { tenantId: string; branchId: string };
  const tenant = { p_tenant_id: company.tenantId };
  const branch = { ...tenant, p_branch_id: company.branchId };
  const category = await rpc('create_catalog_item', {
    ...tenant,
    p_kind: 'categories',
    p_name: 'Bebidas',
  });
  await rpc('change_catalog_lifecycle', {
    ...tenant,
    p_kind: 'categories',
    p_item_id: category,
    p_expected_version: 1,
    p_operation: 'activate',
  });
  const product = await rpc('create_catalog_item', {
    ...tenant,
    p_kind: 'products',
    p_name: 'Latte',
    p_parent_id: category,
    p_sku: 'LATTE',
    p_type: 'prepared',
  });
  const variant = await rpc('create_catalog_item', {
    ...tenant,
    p_kind: 'variants',
    p_name: 'Grande',
    p_parent_id: product,
    p_sku: 'LATTE-G',
  });
  const rule = await rpc('create_publication_tax_rule', {
    ...tenant,
    p_code: 'DEMO',
    p_name: 'Regla sintética',
    p_jurisdiction: 'Solo pruebas',
    p_kind: 'transfer',
    p_rate: '0.16',
    p_inclusive: false,
  });
  const effectiveAt = new Date(Date.now() + 4500).toISOString();
  await rpc('schedule_variant_revision', {
    ...tenant,
    p_variant_id: variant,
    p_branch_id: null,
    p_expected_version: 1,
    p_effective_at: effectiveAt,
    p_currency: 'MXN',
    p_amount: '50.00',
  });
  await rpc('schedule_variant_revision', {
    ...branch,
    p_variant_id: variant,
    p_expected_version: 2,
    p_effective_at: effectiveAt,
    p_channel: 'pos',
    p_enabled: true,
  });
  await expect
    .poll(
      async () =>
        (
          await call('publish_variant', {
            ...branch,
            p_variant_id: variant,
            p_expected_version: 3,
            p_tax_rule: rule,
            p_channel: 'pos',
          })
        ).status(),
      { timeout: 15_000 },
    )
    .toBe(200);

  await page.goto('/auth');
  await page.getByLabel('Correo', { exact: true }).fill(email);
  await page.getByLabel('Contraseña', { exact: true }).fill(password);
  await page.getByRole('button', { name: 'Entrar', exact: true }).click();
  await page.getByRole('link', { name: 'Elegir empresa y sucursal' }).click();
  await page
    .getByRole('combobox', { name: 'Empresa', exact: true })
    .selectOption(company.tenantId);
  await page
    .getByRole('combobox', { name: 'Sucursal', exact: true })
    .selectOption(company.branchId);
  await page.getByRole('button', { name: 'Usar esta sucursal' }).click();
  await expect(page.getByRole('main').getByRole('status')).toContainText(
    'Café POS',
  );
  await page.goto('/pos');
  await page
    .getByRole('combobox', { name: 'Variante' })
    .selectOption({ label: 'Latte · Grande · LATTE-G' });
  await page.getByRole('textbox', { name: 'Cantidad' }).fill('2');
  await page.getByRole('button', { name: 'Agregar variante' }).click();
  await page.getByRole('button', { name: 'Calcular cotización' }).click();
  await expect(page.getByText('116.00 MXN', { exact: true })).toBeVisible();
  await page.reload();
  await expect(page.getByText('Latte · Grande × 2')).toBeVisible();
  await page.getByRole('button', { name: 'Guardar pedido borrador' }).click();
  await expect(page.getByRole('status')).toContainText(
    'Pedido borrador guardado',
  );
  await page.getByRole('link', { name: 'Abrir borrador guardado' }).click();
  await expect(
    page.getByRole('list', { name: 'Partidas guardadas' }),
  ).toContainText('Latte · Grande × 2');
  await expect(
    page.getByText('116.00 MXN', { exact: true }).last(),
  ).toBeVisible();

  const draftUrl = page.url();
  await page.evaluate(() => sessionStorage.clear());
  await page.reload();
  await expect(
    page.getByRole('list', { name: 'Partidas guardadas' }),
  ).toContainText('Latte · Grande × 2');
  await page
    .getByRole('link', { name: 'Volver a los borradores recientes' })
    .click();
  const saved = (await rpc('pos_order_drafts', branch)) as { id: string }[];
  expect(saved).toHaveLength(1);
  await page.getByRole('link', { name: new RegExp(saved[0].id) }).click();
  await expect(page).toHaveURL(draftUrl);
  await page.getByRole('link', { name: 'Editar borrador' }).click();
  await page
    .getByRole('textbox', { name: 'Cantidad para Latte · Grande' })
    .fill('3');
  await page.getByRole('button', { name: 'Actualizar cantidad' }).click();
  await page
    .getByRole('button', { name: 'Guardar cambios al borrador' })
    .click();
  await expect(page).toHaveURL(draftUrl);
  await expect(
    page.getByRole('list', { name: 'Partidas guardadas' }),
  ).toContainText('Latte · Grande × 3');
  await expect(
    page.getByText('174.00 MXN', { exact: true }).last(),
  ).toBeVisible();

  const editLine = {
    id: crypto.randomUUID(),
    variantId: variant,
    quantity: '4',
    modifierIds: [],
  };
  const concurrentEdits = await Promise.all(
    ['4', '5'].map((quantity) =>
      call('edit_order_draft', {
        ...branch,
        p_order_id: saved[0].id,
        p_expected_version: 2,
        p_key: crypto.randomUUID(),
        p_lines: [{ ...editLine, quantity }],
      }),
    ),
  );
  expect(concurrentEdits.map((response) => response.status()).sort()).toEqual([
    200, 409,
  ]);

  const requestBody = {
    ...branch,
    p_key: crypto.randomUUID(),
    p_lines: [
      {
        id: crypto.randomUUID(),
        variantId: variant,
        quantity: '1',
        modifierIds: [],
      },
    ],
  };
  const ids = await Promise.all(
    Array.from({ length: 8 }, () => rpc('save_order_draft', requestBody)),
  );
  expect(new Set(ids).size).toBe(1);
  expect(await rpc('pos_order_drafts', branch)).toHaveLength(2);

  const path = '/api/v1/orders';
  const headers = {
    'X-Tenant-Id': company.tenantId,
    'X-Branch-Id': company.branchId,
    'X-Request-Id': crypto.randomUUID(),
  };
  const write = {
    ...headers,
    Origin: 'http://127.0.0.1:3000',
    'Idempotency-Key': crypto.randomUUID(),
  };
  const data = {
    branchId: company.branchId,
    channel: 'pos',
    currency: 'MXN',
    lines: [{ ...editLine, id: crypto.randomUUID(), quantity: '2' }],
  };
  expect((await request.get(path, { headers })).status()).toBe(401);
  const badOrigin = await page.request.post(path, {
    headers: { ...write, Origin: 'https://example.test' },
    data,
  });
  expect(badOrigin.status()).toBe(403);
  const badCurrency = await page.request.post(path, {
    headers: write,
    data: { ...data, currency: 'USD' },
  });
  expect(badCurrency.status()).toBe(422);
  const newOrder = await page.request.post(path, { headers: write, data });
  expect(newOrder.status(), await newOrder.text()).toBe(201);
  const created = (await newOrder.json()) as {
    data: { id: string };
    meta: { requestId: string };
  };
  expect(created.meta.requestId).toBe(headers['X-Request-Id']);
  const replay = await page.request.post(path, { headers: write, data });
  expect(await replay.json()).toEqual(created);
  const incompatible = await page.request.post(path, {
    headers: write,
    data: { ...data, currency: 'USD' },
  });
  expect(incompatible.status()).toBe(409);
  expect((await incompatible.json()).code).toBe('IDEMPOTENCY_CONFLICT');

  const detailUrl = path + '/' + created.data.id;
  const editing = { ...write, 'Idempotency-Key': crypto.randomUUID() };
  const change = {
    expectedVersion: 1,
    lines: data.lines.map((item) => ({ ...item, quantity: '3' })),
  };
  const patched = await page.request.patch(detailUrl, {
    headers: editing,
    data: change,
  });
  expect(patched.status(), await patched.text()).toBe(200);
  expect((await patched.json()).data.version).toBe(2);
  const retry = await page.request.patch(detailUrl, {
    headers: { ...editing, 'Idempotency-Key': crypto.randomUUID() },
    data: change,
  });
  expect(retry.status()).toBe(409);
  expect((await retry.json()).code).toBe('VERSION_CONFLICT');

  const detail = await page.request.get(detailUrl, { headers });
  expect(detail.status(), await detail.text()).toBe(200);
  expect((await detail.json()).data).toMatchObject({
    id: created.data.id,
    total: '174.00',
    currency: 'MXN',
  });
  const listing = await page.request.get(path + '?limit=1', { headers });
  expect(listing.status(), await listing.text()).toBe(200);
  const first = (await listing.json()) as {
    data: { id: string }[];
    meta: { nextCursor: string };
  };
  expect(first.data[0].id).toBe(created.data.id);
  const next = await page.request.get(
    path + '?limit=2&cursor=' + first.meta.nextCursor,
    { headers },
  );
  expect(next.status(), await next.text()).toBe(200);
  const others = (await next.json()) as {
    data: { id: string }[];
    meta: { nextCursor: null };
  };
  expect(others.data).toHaveLength(2);
  expect(others.data.map((item) => item.id)).not.toContain(created.data.id);
  expect(others.meta.nextCursor).toBeNull();
  expect(
    (
      await page.request.get(path + '?cursor=' + first.meta.nextCursor + 'x', {
        headers,
      })
    ).status(),
  ).toBe(422);
  const foreign = (await rpc('onboard_company', {
    p_request_id: crypto.randomUUID(),
    p_name: 'Otro POS',
    p_slug: 'other-pos-' + suffix,
    p_branch_name: 'Norte',
    p_currency: 'MXN',
    p_timezone: 'America/Tijuana',
    p_cutoff: '04:00',
  })) as { tenantId: string; branchId: string };
  const otherHeaders = {
    'X-Tenant-Id': foreign.tenantId,
    'X-Branch-Id': foreign.branchId,
  };
  expect(
    (await page.request.get(detailUrl, { headers: otherHeaders })).status(),
  ).toBe(404);
  expect(
    (
      await page.request.get(path + '?cursor=' + first.meta.nextCursor, {
        headers: otherHeaders,
      })
    ).status(),
  ).toBe(422);
});
