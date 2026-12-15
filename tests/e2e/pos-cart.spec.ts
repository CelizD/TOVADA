import AxeBuilder from '@axe-core/playwright';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { expect, test } from '@playwright/test';

const api = process.env.SUPABASE_URL;
const apikey = process.env.SUPABASE_PUBLISHABLE_KEY;
const stockDb = process.env.TAVORA_E2E_DB_URL;
const execFileAsync = promisify(execFile);

test('quotes a published variant and retrieves a saved POS draft', async ({
  page,
  request,
}) => {
  test.skip(!api || !apikey, 'Requires isolated Supabase');
  test.setTimeout(180_000);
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
    .getByRole('searchbox', { name: 'Buscar por nombre o SKU' })
    .fill('latte-g');
  await page.getByRole('button', { name: 'Buscar', exact: true }).click();
  await expect(page).toHaveURL(/buscar=latte-g/);
  await page.getByRole('button', { name: /Latte · Grande/ }).click();
  await page.getByRole('textbox', { name: 'Cantidad' }).fill('2');
  await page.getByRole('button', { name: 'Agregar variante' }).click();
  await page.getByRole('button', { name: 'Calcular cotización' }).click();
  await expect(page.getByText('116.00 MXN', { exact: true })).toBeVisible();
  await page.setViewportSize({ width: 360, height: 800 });
  await page.getByRole('button', { name: 'Carrito (1)', exact: true }).click();
  const saveDraft = page.getByRole('button', {
    name: 'Guardar pedido borrador',
  });
  await expect(saveDraft).toBeVisible();
  expect((await saveDraft.boundingBox())?.height).toBeGreaterThanOrEqual(44);
  expect(
    await page.evaluate(() => document.documentElement.scrollWidth),
  ).toBeLessThanOrEqual(360);

  await page.context().setOffline(true);
  try {
    await expect(
      page.getByText(/Sin conexión. El carrito se conserva/),
    ).toBeVisible();
    await expect(saveDraft).toBeDisabled();
    await expect(page.getByText('Latte · Grande × 2')).toBeVisible();
  } finally {
    await page.context().setOffline(false);
  }
  await expect(saveDraft).toBeEnabled();
  await page.setViewportSize({ width: 1280, height: 800 });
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
    .getByRole('link', { name: 'Volver a los pedidos recientes' })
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

  if (!stockDb) return;
  const db = new URL(stockDb);
  if (
    !['127.0.0.1', 'localhost'].includes(db.hostname) ||
    !['127.0.0.1', 'localhost'].includes(new URL(api!).hostname)
  )
    throw new Error('Stock fixtures require a local Supabase stack');

  const bottle = await rpc('create_catalog_item', {
    ...tenant,
    p_kind: 'products',
    p_name: 'Agua E2E',
    p_parent_id: category,
    p_sku: 'BOTELLA',
    p_type: 'stocked',
  });
  const bottleVariant = (await rpc('create_catalog_item', {
    ...tenant,
    p_kind: 'variants',
    p_name: 'Botella',
    p_parent_id: bottle,
    p_sku: 'BOTELLA-G',
  })) as string;
  const bottleStart = new Date(Date.now() + 4500).toISOString();
  await rpc('schedule_variant_revision', {
    ...tenant,
    p_variant_id: bottleVariant,
    p_branch_id: null,
    p_expected_version: 1,
    p_effective_at: bottleStart,
    p_currency: 'MXN',
    p_amount: '20.00',
  });
  await rpc('schedule_variant_revision', {
    ...branch,
    p_variant_id: bottleVariant,
    p_expected_version: 2,
    p_effective_at: bottleStart,
    p_channel: 'pos',
    p_enabled: true,
  });
  await expect
    .poll(
      async () =>
        (
          await call('publish_variant', {
            ...branch,
            p_variant_id: bottleVariant,
            p_expected_version: 3,
            p_tax_rule: rule,
            p_channel: 'pos',
          })
        ).status(),
      { timeout: 15_000 },
    )
    .toBe(200);
  try {
    await execFileAsync('psql', [
      stockDb,
      '-v',
      'ON_ERROR_STOP=1',
      '-v',
      'tenant=' + company.tenantId,
      '-v',
      'branch=' + company.branchId,
      '-v',
      'variant=' + bottleVariant,
      '-f',
      'tests/integration/pos-stock-fixture.sql',
    ]);
  } catch {
    throw new Error('Unable to seed the disposable POS stock fixture');
  }

  function writeKey() {
    return { ...write, 'Idempotency-Key': crypto.randomUUID() };
  }

  async function stockDraft() {
    const response = await page.request.post(path, {
      headers: writeKey(),
      data: {
        ...data,
        lines: [
          {
            id: crypto.randomUUID(),
            variantId: bottleVariant,
            quantity: '1',
            modifierIds: [],
          },
        ],
      },
    });
    expect(response.status(), await response.text()).toBe(201);
    return ((await response.json()) as { data: { id: string } }).data.id;
  }

  function confirmUrl(id: string) {
    return path + '/' + id + '/confirm';
  }

  const apiOrder = await stockDraft();
  const confirmHeaders = writeKey();
  const command = { expectedVersion: 1 };
  const forged = await page.request.post(confirmUrl(apiOrder), {
    headers: { ...confirmHeaders, Origin: 'https://example.test' },
    data: command,
  });
  expect(forged.status()).toBe(403);
  const wrongBranch = await page.request.post(confirmUrl(apiOrder), {
    headers: { ...confirmHeaders, ...otherHeaders },
    data: command,
  });
  expect(wrongBranch.status()).toBe(404);
  const confirmation = await page.request.post(confirmUrl(apiOrder), {
    headers: confirmHeaders,
    data: command,
  });
  expect(confirmation.status(), await confirmation.text()).toBe(200);
  const receipt = {
    orderId: apiOrder,
    status: 'confirmed',
    version: 2,
    requestId: headers['X-Request-Id'],
  };
  expect(await confirmation.json()).toEqual(receipt);
  const confirmationRetry = await page.request.post(confirmUrl(apiOrder), {
    headers: confirmHeaders,
    data: command,
  });
  expect(await confirmationRetry.json()).toEqual(receipt);
  const rejectedEdit = await page.request.patch(path + '/' + apiOrder, {
    headers: writeKey(),
    data: change,
  });
  expect(rejectedEdit.status()).toBe(404);
  const confirmedDetail = await page.request.get(path + '/' + apiOrder, {
    headers,
  });
  expect((await confirmedDetail.json()).data).toMatchObject({
    id: apiOrder,
    status: 'confirmed',
    folio: 'POS-1',
    total: '23.20',
  });

  const { stdout: registerOutput } = await execFileAsync('psql', [
    stockDb,
    '-qAt',
    '-v',
    'ON_ERROR_STOP=1',
    '-v',
    'tenant=' + company.tenantId,
    '-v',
    'branch=' + company.branchId,
    '-f',
    'tests/integration/pos-cash-fixture.sql',
  ]);
  const cashSession = (await rpc('open_cash_session', {
    ...branch,
    p_register_id: registerOutput.trim(),
    p_opening_amounts: { MXN: '10.00', USD: '0.00' },
    p_operation_id: crypto.randomUUID(),
  })) as { sessionId: string };
  const paymentUrl = path + '/' + apiOrder + '/payments';
  const paymentHeaders = writeKey();
  const payment = {
    method: 'cash',
    cashSessionId: cashSession.sessionId,
    currency: 'MXN',
    amount: '10.00',
    received: '20.00',
    expectedVersion: 2,
  };
  const forgedPayment = await page.request.post(paymentUrl, {
    headers: { ...paymentHeaders, Origin: 'https://example.test' },
    data: payment,
  });
  expect(forgedPayment.status()).toBe(403);
  const foreignPayment = await page.request.post(paymentUrl, {
    headers: { ...paymentHeaders, ...otherHeaders },
    data: payment,
  });
  expect(foreignPayment.status()).toBe(404);
  const stalePayment = await page.request.post(paymentUrl, {
    headers: paymentHeaders,
    data: { ...payment, expectedVersion: 1 },
  });
  expect(stalePayment.status()).toBe(409);
  expect((await stalePayment.json()).code).toBe('VERSION_CONFLICT');
  const invalidPayment = await page.request.post(paymentUrl, {
    headers: paymentHeaders,
    data: { ...payment, amount: '10.001' },
  });
  expect(invalidPayment.status()).toBe(422);
  const captured = await page.request.post(paymentUrl, {
    headers: paymentHeaders,
    data: payment,
  });
  expect(captured.status(), await captured.text()).toBe(201);
  const capturedBody = await captured.json();
  expect(capturedBody.data).toMatchObject({
    orderId: apiOrder,
    status: 'captured',
    version: 1,
    cashSessionVersion: 2,
    applied: '10.00',
    change: '10.00',
    remaining: '13.20',
  });
  const capturedRetry = await page.request.post(paymentUrl, {
    headers: paymentHeaders,
    data: payment,
  });
  expect(capturedRetry.status()).toBe(201);
  expect(await capturedRetry.json()).toEqual(capturedBody);
  const changedPayment = await page.request.post(paymentUrl, {
    headers: paymentHeaders,
    data: { ...payment, expectedVersion: 1 },
  });
  expect(changedPayment.status()).toBe(409);
  expect((await changedPayment.json()).code).toBe('IDEMPOTENCY_CONFLICT');
  const excessivePayment = await page.request.post(paymentUrl, {
    headers: writeKey(),
    data: { ...payment, amount: '13.21' },
  });
  expect(excessivePayment.status()).toBe(409);
  expect((await excessivePayment.json()).code).toBe('INVALID_STATE');
  const finalPayment = await page.request.post(paymentUrl, {
    headers: writeKey(),
    data: { ...payment, amount: '13.20' },
  });
  expect(finalPayment.status(), await finalPayment.text()).toBe(201);
  expect((await finalPayment.json()).data).toMatchObject({
    remaining: '0.00',
    change: '6.80',
    cashSessionVersion: 3,
  });
  const cashState = await rpc('cash_session_state', {
    ...branch,
    p_cash_session_id: cashSession.sessionId,
  });
  expect(cashState).toMatchObject({
    version: '3',
    balances: [
      { currency: 'MXN', opening: '10.00', available: '33.20' },
      { currency: 'USD', opening: '0.00', available: '0.00' },
    ],
  });

  const refundUrl =
    '/api/v1/payments/' + capturedBody.data.paymentId + '/refunds';
  const refund = { amount: '4.00', currency: 'MXN', reason: 'Producto dañado' };
  const refundHeaders = writeKey();
  const forgedRefund = await page.request.post(refundUrl, {
    headers: { ...refundHeaders, Origin: 'https://example.test' },
    data: refund,
  });
  expect(forgedRefund.status()).toBe(403);
  const foreignRefund = await page.request.post(refundUrl, {
    headers: { ...refundHeaders, ...otherHeaders },
    data: refund,
  });
  expect(foreignRefund.status()).toBe(404);
  const wrongCurrency = await page.request.post(refundUrl, {
    headers: writeKey(),
    data: { ...refund, currency: 'USD' },
  });
  expect(wrongCurrency.status()).toBe(422);
  const fractionalRefund = await page.request.post(refundUrl, {
    headers: writeKey(),
    data: { ...refund, amount: '4.001' },
  });
  expect(fractionalRefund.status()).toBe(422);
  const requestedRefund = await page.request.post(refundUrl, {
    headers: refundHeaders,
    data: refund,
  });
  expect(requestedRefund.status(), await requestedRefund.text()).toBe(201);
  const requestedBody = await requestedRefund.json();
  expect(requestedBody.data).toMatchObject({
    status: 'requested',
    version: 1,
    approvalRequired: true,
    amount: '4.00',
    refundableRemaining: '6.00',
  });
  const refundReplay = await page.request.post(refundUrl, {
    headers: refundHeaders,
    data: refund,
  });
  expect(refundReplay.status()).toBe(201);
  expect(await refundReplay.json()).toEqual(requestedBody);
  const changedRefund = await page.request.post(refundUrl, {
    headers: refundHeaders,
    data: { ...refund, amount: '5.00' },
  });
  expect(changedRefund.status()).toBe(409);
  expect((await changedRefund.json()).code).toBe('IDEMPOTENCY_CONFLICT');
  const excessiveRefund = await page.request.post(refundUrl, {
    headers: writeKey(),
    data: { ...refund, amount: '6.01' },
  });
  expect(excessiveRefund.status()).toBe(422);
  expect((await excessiveRefund.json()).code).toBe('REFUND_LIMIT');

  const refundId = requestedBody.data.refundId as string;
  const refundPath = '/api/v1/refunds/' + refundId;
  const refundDetail = await page.request.get(refundPath, { headers });
  expect((await refundDetail.json()).data).toMatchObject({
    refundId,
    status: 'requested',
    version: 1,
    amount: '4.00',
  });
  expect(
    (await page.request.get(refundPath, { headers: otherHeaders })).status(),
  ).toBe(404);
  // Approval and execution require step-up (aal2); this browser session is aal1.
  const stepUp = await page.request.post(refundPath + '/decision', {
    headers: writeKey(),
    data: { expectedVersion: 1, decision: 'approve' },
  });
  expect(stepUp.status()).toBe(403);
  expect((await stepUp.json()).code).toBe('FORBIDDEN');
  const noExecution = await page.request.post(refundPath + '/execute', {
    headers: writeKey(),
    data: { expectedVersion: 1, cashSessionId: cashSession.sessionId },
  });
  expect(noExecution.status()).toBe(403);
  const staleCancel = await page.request.post(refundPath + '/cancel', {
    headers: writeKey(),
    data: { expectedVersion: 9 },
  });
  expect(staleCancel.status()).toBe(409);
  expect((await staleCancel.json()).code).toBe('VERSION_CONFLICT');
  const cancelHeaders = writeKey();
  const cancelled = await page.request.post(refundPath + '/cancel', {
    headers: cancelHeaders,
    data: { expectedVersion: 1 },
  });
  expect(cancelled.status(), await cancelled.text()).toBe(200);
  expect((await cancelled.json()).data).toMatchObject({
    refundId,
    status: 'cancelled',
    version: 2,
  });
  const cancelledAgain = await page.request.post(refundPath + '/cancel', {
    headers: cancelHeaders,
    data: { expectedVersion: 1 },
  });
  expect(cancelledAgain.status()).toBe(200);
  const releasedRefund = await page.request.post(refundUrl, {
    headers: writeKey(),
    data: { ...refund, amount: '10.00' },
  });
  expect(releasedRefund.status(), await releasedRefund.text()).toBe(201);
  expect((await releasedRefund.json()).data.refundableRemaining).toBe('0.00');
  expect((await page.request.get(refundPath, { headers })).status()).toBe(200);

  const browserOrder = await stockDraft();
  await page.goto('/pos?pedido=' + browserOrder);
  await page.getByText('Confirmar pedido', { exact: true }).click();
  await page.getByRole('button', { name: 'Confirmar y reservar' }).click();
  // The confirmation runs a server action (reservations, redirect and render); give it room under load and, if the
  // server rejects it, fail with the message the screen shows instead of a bare timeout.
  const orderConfirmed = page.getByRole('heading', {
    name: 'Pedido confirmado',
  });
  const orderRejected = page.getByRole('main').getByRole('alert');
  await expect(orderConfirmed.or(orderRejected).first()).toBeVisible({
    timeout: 20_000,
  });
  if (!(await orderConfirmed.isVisible()) && (await orderRejected.count()) > 0)
    throw new Error(
      'Confirmation orderRejected: ' +
        (await orderRejected.first().innerText()),
    );
  await expect(orderConfirmed).toBeVisible();
  await expect(page.getByText('Folio POS-2', { exact: true })).toBeVisible();
  await page.reload();
  await expect(page.getByText('Folio POS-2', { exact: true })).toBeVisible();

  const checkout = page.getByRole('heading', { name: 'Cobro en efectivo' });
  await expect(checkout).toBeVisible();
  await expect(page.getByText('Saldo pendiente: 23.20 MXN')).toBeVisible();
  await page.getByLabel('Caja abierta').selectOption(cashSession.sessionId);
  await page.getByLabel('Importe a cobrar').fill('10.00');
  await page.getByLabel('Efectivo recibido').fill('20.00');
  await expect(page.getByText('Cambio previsto: 10.00 MXN')).toBeVisible();
  const browserPaymentUrl = '**/api/v1/orders/' + browserOrder + '/payments';
  await page.route(browserPaymentUrl, async (route) => {
    const response = await route.fetch();
    expect(response.status()).toBe(201);
    await route.abort();
  });
  await page.getByRole('button', { name: 'Registrar cobro' }).click();
  await expect(
    page.getByText('Respuesta no confirmada.', { exact: false }),
  ).toBeVisible();
  await page.unroute(browserPaymentUrl);
  await page.reload();
  await expect(page.getByText('Saldo pendiente: 13.20 MXN')).toBeVisible();
  await page.getByRole('button', { name: 'Reintentar cobro' }).click();
  await expect(page.getByText('Cobro registrado: 10.00 MXN')).toBeVisible();
  await page.getByLabel('Efectivo recibido').fill('15.00');
  await page.getByRole('button', { name: 'Registrar cobro' }).click();
  await expect(page.getByText('Pedido pagado.')).toBeVisible();
  await page.reload();
  await expect(page.getByText('Saldo pendiente: 0.00 MXN')).toBeVisible();
  await expect(
    page.getByRole('button', { name: 'Registrar cobro' }),
  ).toHaveCount(0);

  // RD-07.03 cut 3: refund panel (server-confirmed maximum, lost response, cancellation).
  await expect(
    page.getByRole('heading', { name: 'Devoluciones en efectivo' }),
  ).toBeVisible();
  await expect(page.getByText('Máximo reembolsable: 10.00 MXN')).toBeVisible();
  await expect(
    page.getByText('No hay devoluciones activas en este pedido.'),
  ).toBeVisible();
  await page.getByLabel('Importe a devolver').fill('3.00');
  await page.getByLabel('Motivo').fill('Producto dañado');
  const refundRoute = '**/api/v1/payments/*/refunds';
  await page.route(refundRoute, async (route) => {
    const response = await route.fetch();
    expect(response.status()).toBe(201);
    await route.abort();
  });
  await page.getByRole('button', { name: 'Solicitar devolución' }).click();
  await expect(
    page.getByText('Respuesta no confirmada.', { exact: false }),
  ).toBeVisible();
  await page.unroute(refundRoute);
  await page.reload();
  await expect(
    page.getByText('Operación pendiente de confirmar', { exact: false }),
  ).toBeVisible();
  await page.getByRole('button', { name: 'Reintentar operación' }).click();
  await expect(
    page.getByText('Listo: devolución solicitada por 3.00 MXN.'),
  ).toBeVisible();
  await expect(
    page.getByText('3.00 MXN · Pendiente de aprobación'),
  ).toBeVisible();
  await page.reload();
  await expect(
    page.getByText('3.00 MXN · Pendiente de aprobación'),
  ).toBeVisible();
  await expect(page.getByText('Máximo reembolsable: 7.00 MXN')).toBeVisible();
  const refundAudit = await new AxeBuilder({ page })
    .include('section[aria-labelledby="refund-title"]')
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'])
    .analyze();
  expect(refundAudit.violations).toEqual([]);
  await page.getByRole('button', { name: 'Cancelar solicitud' }).click();
  await expect(page.getByText('Listo: solicitud cancelada.')).toBeVisible();
  await expect(
    page.getByText('No hay devoluciones activas en este pedido.'),
  ).toBeVisible();
  await expect(page.getByText('Máximo reembolsable: 10.00 MXN')).toBeVisible();

  // RD-07.04 cut A2: shift close (server-confirmed expected cash, difference with reason, lost response).
  const shiftPath = '/api/v1/cash-sessions/' + cashSession.sessionId;
  const shiftState = await page.request.get(shiftPath, { headers });
  expect(shiftState.status()).toBe(200);
  const shiftBody = (await shiftState.json()).data as {
    status: string;
    version: number;
    balances: { currency: string; opening: string; available: string }[];
    closures: unknown;
  };
  expect(shiftBody).toMatchObject({ status: 'open', closures: null });
  const mxn = shiftBody.balances.find((item) => item.currency === 'MXN')!;
  const usd = shiftBody.balances.find((item) => item.currency === 'USD')!;
  expect(mxn.opening).toBe('10.00');
  expect(usd.available).toBe('0.00');
  const availableMinor = BigInt(mxn.available.replace('.', ''));
  expect(availableMinor).toBeGreaterThan(1000n);
  const minorText = (minor: bigint) =>
    (minor < 0n ? '-' : '') +
    (minor < 0n ? -minor : minor)
      .toString()
      .padStart(3, '0')
      .replace(/(\d\d)$/, '.$1');
  const countedMinor = availableMinor - 50n;
  const closeUrl = shiftPath + '/close';
  const closeBody = {
    expectedVersion: shiftBody.version,
    counts: [
      {
        currency: 'MXN',
        counted: minorText(countedMinor),
        reason: 'Billete roto',
      },
      { currency: 'USD', counted: '0.00' },
    ],
  };
  const closeHeaders = writeKey();
  expect(
    (
      await page.request.post(closeUrl, {
        headers: { ...closeHeaders, Origin: 'https://example.test' },
        data: closeBody,
      })
    ).status(),
  ).toBe(403);
  expect(
    (
      await page.request.post(closeUrl, {
        headers: { ...closeHeaders, ...otherHeaders },
        data: closeBody,
      })
    ).status(),
  ).toBe(404);
  expect(
    (await page.request.get(shiftPath, { headers: otherHeaders })).status(),
  ).toBe(404);
  const unkeyed = { ...closeHeaders } as Record<string, string>;
  delete unkeyed['Idempotency-Key'];
  expect(
    (
      await page.request.post(closeUrl, { headers: unkeyed, data: closeBody })
    ).status(),
  ).toBe(422);
  const staleClose = await page.request.post(closeUrl, {
    headers: closeHeaders,
    data: { ...closeBody, expectedVersion: shiftBody.version + 5 },
  });
  expect(staleClose.status()).toBe(409);
  expect((await staleClose.json()).code).toBe('VERSION_CONFLICT');
  const noReason = await page.request.post(closeUrl, {
    headers: closeHeaders,
    data: {
      ...closeBody,
      counts: [
        { currency: 'MXN', counted: minorText(countedMinor) },
        closeBody.counts[1],
      ],
    },
  });
  expect(noReason.status()).toBe(422);
  const missingCurrency = await page.request.post(closeUrl, {
    headers: closeHeaders,
    data: { ...closeBody, counts: [closeBody.counts[0]] },
  });
  expect(missingCurrency.status()).toBe(422);
  expect((await page.request.get(shiftPath, { headers })).status()).toBe(200);

  await page.goto('/pos');
  const shiftPanel = page.locator('section[aria-labelledby="shift-title"]');
  await expect(
    shiftPanel.getByRole('heading', { name: 'Turno de caja' }),
  ).toBeVisible();
  const shiftCard = shiftPanel.getByRole('listitem').filter({
    has: page.getByRole('heading', { name: 'Caja POS-E2E · abierta' }),
  });
  await expect(shiftCard).toBeVisible();
  await expect(
    shiftCard.getByText(
      'efectivo disponible según el sistema ' + mxn.available,
    ),
  ).toBeVisible();
  await shiftCard
    .getByLabel('Efectivo contado MXN')
    .fill(minorText(countedMinor));
  await expect(shiftCard.getByText('Diferencia MXN: -0.50')).toBeVisible();
  await shiftCard.getByLabel('Efectivo contado USD').fill('0');
  await shiftCard.getByRole('button', { name: 'Cerrar turno' }).click();
  await expect(
    shiftPanel.getByText('Explica el motivo de cada diferencia', {
      exact: false,
    }),
  ).toBeVisible();
  await shiftCard
    .getByLabel('Motivo de la diferencia MXN')
    .fill('Billete roto');
  const shiftAudit = await new AxeBuilder({ page })
    .include('section[aria-labelledby="shift-title"]')
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'])
    .analyze();
  expect(shiftAudit.violations).toEqual([]);
  const closeRoute = '**/api/v1/cash-sessions/*/close';
  await page.route(closeRoute, async (route) => {
    const response = await route.fetch();
    expect(response.status()).toBe(200);
    await route.abort();
  });
  await shiftCard.getByRole('button', { name: 'Cerrar turno' }).click();
  await expect(
    page.getByText('Respuesta no confirmada.', { exact: false }),
  ).toBeVisible();
  await page.unroute(closeRoute);
  await page.reload();
  await expect(
    page.getByText('Operación pendiente de confirmar', { exact: false }),
  ).toBeVisible();
  await page.getByRole('button', { name: 'Reintentar operación' }).click();
  await expect(page.getByText('Listo: turno cerrado.')).toBeVisible();
  await expect(
    page.getByText(
      'MXN: esperado ' +
        mxn.available +
        ', contado ' +
        minorText(countedMinor) +
        ', diferencia -0.50',
    ),
  ).toBeVisible();
  const closedState = await page.request.get(shiftPath, { headers });
  expect((await closedState.json()).data).toMatchObject({
    status: 'closed',
    closures: [
      {
        currency: 'MXN',
        expected: mxn.available,
        counted: minorText(countedMinor),
        difference: '-0.50',
      },
      {
        currency: 'USD',
        expected: '0.00',
        counted: '0.00',
        difference: '0.00',
      },
    ],
  });
  const afterClose = await page.request.post(closeUrl, {
    headers: writeKey(),
    data: { ...closeBody, expectedVersion: shiftBody.version + 1 },
  });
  expect(afterClose.status()).toBe(409);
  expect((await afterClose.json()).code).toBe('INVALID_STATE');
  await page.reload();
  const closedCard = shiftPanel.getByRole('listitem').filter({
    has: page.getByRole('heading', { name: 'Caja POS-E2E · cerrada' }),
  });
  await expect(closedCard).toBeVisible();
  await closedCard.getByLabel('Fondo inicial MXN').fill('100');
  await closedCard.getByRole('button', { name: 'Abrir turno' }).click();
  await expect(page.getByText('Listo: turno abierto.')).toBeVisible();
  await expect(
    shiftPanel.getByRole('heading', { name: 'Caja POS-E2E · abierta' }),
  ).toBeVisible();

  // RD-07.04 cut B: manual exchange rate (ADR-019): contract, isolation, idempotency and panel.
  const ratesPath = '/api/v1/exchange-rates';
  const emptyRates = await page.request.get(ratesPath, { headers });
  expect(emptyRates.status()).toBe(200);
  expect((await emptyRates.json()).data).toEqual([]);
  const rateFrom = new Date(Date.now() - 3600 * 1000).toISOString();
  const rateUntil = new Date(Date.now() + 3 * 24 * 3600 * 1000).toISOString();
  const rateBody = {
    currency: 'USD',
    rate: '18.5',
    effectiveFrom: rateFrom,
    validUntil: rateUntil,
    source: 'Tasa del día',
  };
  const rateHeaders = writeKey();
  // A tenant the user does not belong to (the "other" company above is the user's own).
  const unknownScope = {
    'X-Tenant-Id': crypto.randomUUID(),
    'X-Branch-Id': crypto.randomUUID(),
  };
  expect(
    (
      await page.request.post(ratesPath, {
        headers: { ...rateHeaders, Origin: 'https://example.test' },
        data: rateBody,
      })
    ).status(),
  ).toBe(403);
  expect(
    (
      await page.request.post(ratesPath, {
        headers: { ...rateHeaders, ...unknownScope },
        data: rateBody,
      })
    ).status(),
  ).toBe(404);
  for (const bad of [
    { ...rateBody, rate: '0' },
    { ...rateBody, currency: 'MXN' },
    {
      ...rateBody,
      validUntil: new Date(Date.now() + 9 * 24 * 3600 * 1000).toISOString(),
    },
    { ...rateBody, tenantId: company.tenantId },
  ]) {
    expect(
      (
        await page.request.post(ratesPath, { headers: writeKey(), data: bad })
      ).status(),
    ).toBe(422);
  }
  const recorded = await page.request.post(ratesPath, {
    headers: rateHeaders,
    data: rateBody,
  });
  expect(recorded.status()).toBe(201);
  const recordedBody = await recorded.json();
  expect(recordedBody.data).toMatchObject({
    currency: 'USD',
    rate: '18.5000000000',
  });
  const rateReplay = await page.request.post(ratesPath, {
    headers: rateHeaders,
    data: rateBody,
  });
  expect(rateReplay.status()).toBe(201);
  expect(await rateReplay.json()).toEqual(recordedBody);
  const changedRate = await page.request.post(ratesPath, {
    headers: rateHeaders,
    data: { ...rateBody, rate: '19' },
  });
  expect(changedRate.status()).toBe(409);
  expect((await changedRate.json()).code).toBe('IDEMPOTENCY_CONFLICT');
  const currentRates = await page.request.get(ratesPath, { headers });
  expect((await currentRates.json()).data).toMatchObject([
    { currency: 'USD', rate: '18.5000000000', source: 'Tasa del día' },
  ]);
  expect(
    (await page.request.get(ratesPath, { headers: unknownScope })).status(),
  ).toBe(404);
  await page.goto('/pos');
  const fxPanel = page.locator('section[aria-labelledby="fx-title"]');
  await expect(
    fxPanel.getByText('Tasa vigente: 18.5000000000 MXN por USD', {
      exact: false,
    }),
  ).toBeVisible();
  const fxAudit = await new AxeBuilder({ page })
    .include('section[aria-labelledby="fx-title"]')
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'])
    .analyze();
  expect(fxAudit.violations).toEqual([]);

  // RD-07.04 cut C: reason threshold and reconciliation panel (API contract and screen).
  const policyPath = '/api/v1/cash-close-policies';
  const policyHeaders = { ...write };
  expect(
    (
      await page.request.put(policyPath, {
        headers: { ...policyHeaders, Origin: 'https://example.test' },
        data: { currency: 'MXN', reasonRequiredAbove: '5.00' },
      })
    ).status(),
  ).toBe(403);
  expect(
    (
      await page.request.put(policyPath, {
        headers: { ...policyHeaders, ...unknownScope },
        data: { currency: 'MXN', reasonRequiredAbove: '5.00' },
      })
    ).status(),
  ).toBe(404);
  expect(
    (
      await page.request.put(policyPath, {
        headers: policyHeaders,
        data: { currency: 'MXN', reasonRequiredAbove: '-1' },
      })
    ).status(),
  ).toBe(422);
  const setPolicy = await page.request.put(policyPath, {
    headers: policyHeaders,
    data: { currency: 'MXN', reasonRequiredAbove: '5.00' },
  });
  expect(setPolicy.status()).toBe(200);
  expect((await setPolicy.json()).data).toMatchObject({
    currency: 'MXN',
    reasonRequiredAbove: '5.00',
  });
  const reconcile = await page.request.get('/api/v1/cash-reconciliation', {
    headers,
  });
  expect(reconcile.status()).toBe(200);
  expect(
    (await reconcile.json()).data.every(
      (row: { reconciled: boolean }) => row.reconciled,
    ),
  ).toBe(true);
  await page.goto('/pos');
  const controlPanel = page.locator(
    'section[aria-labelledby="cash-control-title"]',
  );
  await expect(
    controlPanel.getByText(
      'MXN: motivo obligatorio si la diferencia supera 5.00',
    ),
  ).toBeVisible();
  await expect(
    controlPanel.getByRole('heading', { name: /Conciliación con el libro/ }),
  ).toBeVisible();
  const controlAudit = await new AxeBuilder({ page })
    .include('section[aria-labelledby="cash-control-title"]')
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'])
    .analyze();
  expect(controlAudit.violations).toEqual([]);

  // RD-08: floor plan, table sessions and reservations through the HTTP contract and the POS panel.
  const dining = '/api/v1/dining';
  expect(
    (
      await page.request.get(dining + '/floor', { headers: unknownScope })
    ).status(),
  ).toBe(404);
  expect(
    (
      await page.request.post(dining + '/areas', {
        headers: { ...writeKey(), Origin: 'https://example.test' },
        data: { name: 'Salón' },
      })
    ).status(),
  ).toBe(403);
  const { 'Idempotency-Key': omitted, ...withoutKey } = write;
  expect(omitted).toBeTruthy();
  expect(
    (
      await page.request.post(dining + '/areas', {
        headers: withoutKey,
        data: { name: 'Salón' },
      })
    ).status(),
  ).toBe(422);
  const areaHeaders = writeKey();
  const area = await page.request.post(dining + '/areas', {
    headers: areaHeaders,
    data: { name: 'Salón' },
  });
  expect(area.status()).toBe(201);
  const areaId = (await area.json()).data.areaId as string;
  const areaReplay = await page.request.post(dining + '/areas', {
    headers: areaHeaders,
    data: { name: 'Salón' },
  });
  expect((await areaReplay.json()).data.areaId).toBe(areaId);
  const differentBody = await page.request.post(dining + '/areas', {
    headers: areaHeaders,
    data: { name: 'Otro nombre' },
  });
  expect(differentBody.status()).toBe(409);
  expect((await differentBody.json()).code).toBe('IDEMPOTENCY_CONFLICT');
  const tableIds: string[] = [];
  for (const code of ['M1', 'M2', 'M3']) {
    const created = await page.request.post(dining + '/tables', {
      headers: writeKey(),
      data: { areaId, code, capacity: 4 },
    });
    expect(created.status()).toBe(201);
    tableIds.push((await created.json()).data.tableId as string);
  }
  const duplicateCode = await page.request.post(dining + '/tables', {
    headers: writeKey(),
    data: { areaId, code: 'M1', capacity: 4 },
  });
  expect(duplicateCode.status()).toBe(409);
  const [m1, m2, m3] = tableIds as [string, string, string];
  // Only one of two simultaneous openings of the same table wins.
  const openings = await Promise.all(
    [0, 1].map(() =>
      page.request.post(dining + '/sessions', {
        headers: writeKey(),
        data: { tableId: m1, partySize: 2, serverId: null },
      }),
    ),
  );
  expect(openings.map((response) => response.status()).sort()).toEqual([
    201, 409,
  ]);
  const opened = openings.find((response) => response.status() === 201);
  const session = (await opened?.json()).data as {
    sessionId: string;
    version: number;
  };
  expect((await openings.find((r) => r.status() === 409)?.json())?.code).toBe(
    'INVALID_STATE',
  );
  const when = new Date(Date.now() + 2 * 86_400_000);
  const startAt = when.toISOString();
  const endAt = new Date(when.getTime() + 2 * 3_600_000).toISOString();
  const reservation = {
    tableId: m2,
    startAt,
    endAt,
    partySize: 2,
    contactName: 'Ana Prueba',
    contactPhone: '664 555 0100',
    overrideReason: null,
  };
  const reserved = await page.request.post(dining + '/reservations', {
    headers: writeKey(),
    data: reservation,
  });
  expect(reserved.status()).toBe(201);
  const reservationId = (await reserved.json()).data.reservationId as string;
  const overlap = await page.request.post(dining + '/reservations', {
    headers: writeKey(),
    data: { ...reservation, contactName: 'Beto Prueba' },
  });
  expect(overlap.status()).toBe(409);
  expect((await overlap.json()).code).toBe('INVALID_STATE');
  expect(
    (
      await page.request.post(dining + '/reservations', {
        headers: writeKey(),
        data: { ...reservation, tableId: crypto.randomUUID() },
      })
    ).status(),
  ).toBe(404);
  expect(
    (
      await page.request.post(dining + '/reservations', {
        headers: writeKey(),
        data: { ...reservation, partySize: 9 },
      })
    ).status(),
  ).toBe(422);
  const confirmed = await page.request.post(
    dining + '/reservations/' + reservationId + '/confirm',
    { headers: writeKey(), data: { expectedVersion: 1 } },
  );
  expect(confirmed.status()).toBe(200);
  const stale = await page.request.post(
    dining + '/reservations/' + reservationId + '/confirm',
    { headers: writeKey(), data: { expectedVersion: 1 } },
  );
  expect(stale.status()).toBe(409);
  expect(['VERSION_CONFLICT', 'INVALID_STATE']).toContain(
    (await stale.json()).code,
  );
  const tooEarly = await page.request.post(
    dining + '/reservations/' + reservationId + '/no-show',
    { headers: writeKey(), data: { expectedVersion: 2 } },
  );
  expect(tooEarly.status()).toBe(409);
  const second = await page.request.post(dining + '/reservations', {
    headers: writeKey(),
    data: {
      ...reservation,
      tableId: m3,
      startAt: new Date(when.getTime() + 3_600_000).toISOString(),
      endAt: new Date(when.getTime() + 3 * 3_600_000).toISOString(),
      contactName: 'Carla Prueba',
    },
  });
  expect(second.status()).toBe(201);
  const firstPage = await page.request.get(
    dining + '/reservations?limit=1&from=' + new Date().toISOString(),
    { headers },
  );
  expect(firstPage.status()).toBe(200);
  const firstBody = await firstPage.json();
  expect(firstBody.data).toHaveLength(1);
  expect(typeof firstBody.meta.nextCursor).toBe('string');
  const nextPage = await page.request.get(
    dining +
      '/reservations?limit=1&from=' +
      new Date().toISOString() +
      '&after=' +
      firstBody.meta.nextCursor,
    { headers },
  );
  expect((await nextPage.json()).data[0].id).not.toBe(firstBody.data[0].id);
  expect(
    (
      await page.request.get(dining + '/reservations?after=no-cursor', {
        headers,
      })
    ).status(),
  ).toBe(422);
  expect(
    (
      await page.request.get(dining + '/reservations/' + reservationId, {
        headers: unknownScope,
      })
    ).status(),
  ).toBe(404);
  const policy = await page.request.put(dining + '/reservation-policy', {
    headers: writeKey(),
    data: { toleranceMinutes: 20 },
  });
  expect(policy.status()).toBe(200);
  const currentPolicy = await page.request.get(dining + '/reservation-policy', {
    headers,
  });
  expect((await currentPolicy.json()).data).toMatchObject({
    toleranceMinutes: 20,
    isDefault: false,
  });

  await page.goto('/pos');
  const diningPanel = page.locator('section[aria-labelledby="dining-title"]');
  await expect(
    diningPanel.getByRole('heading', { name: 'Mesas y reservaciones' }),
  ).toBeVisible();
  await expect(
    diningPanel.getByText('Mesa M1', { exact: false }).first(),
  ).toBeVisible();
  await expect(
    diningPanel.getByRole('heading', { name: 'Agenda de reservaciones' }),
  ).toBeVisible();
  await expect(diningPanel.getByText('Ana Prueba').first()).toBeVisible();
  const diningAudit = await new AxeBuilder({ page })
    .include('section[aria-labelledby="dining-title"]')
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'])
    .analyze();
  expect(diningAudit.violations).toEqual([]);
  await diningPanel.getByRole('button', { name: 'Cerrar mesa M1' }).click();
  await expect(
    diningPanel.getByText('Listo: mesa M1 cerrada; pasa a limpieza.'),
  ).toBeVisible();
  await diningPanel
    .getByRole('button', { name: 'Marcar mesa M1 lista' })
    .click();
  await expect(diningPanel.getByText('Listo: mesa M1 lista.')).toBeVisible();
  expect(session.version).toBe(1);

  // RD-09: kitchen stations, ticket emission on confirmation, preparation states and the KDS screen.
  const kds = '/api/v1/kds';
  expect(
    (
      await page.request.get(kds + '/tickets', { headers: unknownScope })
    ).status(),
  ).toBe(404);
  expect(
    (
      await page.request.post(kds + '/stations', {
        headers: { ...writeKey(), Origin: 'https://example.test' },
        data: { name: 'Barra', isDefault: false },
      })
    ).status(),
  ).toBe(403);
  const station = await page.request.post(kds + '/stations', {
    headers: writeKey(),
    data: { name: 'Barra', isDefault: false },
  });
  expect(station.status()).toBe(201);
  expect((await station.json()).data.isDefault).toBe(true);
  const sameName = await page.request.post(kds + '/stations', {
    headers: writeKey(),
    data: { name: 'barra', isDefault: false },
  });
  expect(sameName.status()).toBe(409);
  expect(
    (await (await page.request.get(kds + '/config', { headers })).json()).data
      .stations,
  ).toHaveLength(1);
  const kitchenOrder = await stockDraft();
  const kitchenConfirm = await page.request.post(confirmUrl(kitchenOrder), {
    headers: writeKey(),
    data: command,
  });
  expect(kitchenConfirm.status(), await kitchenConfirm.text()).toBe(200);
  const queue = await page.request.get(kds + '/tickets', { headers });
  expect(queue.status()).toBe(200);
  const tickets = (await queue.json()).data.items as {
    id: string;
    folio: string;
    version: number;
    orderKitchenStatus: string;
    lines: { quantity: string }[];
  }[];
  const ticket = tickets.find((item) => item.orderKitchenStatus === 'new');
  expect(ticket?.folio).toMatch(/^POS-/);
  expect(ticket?.lines[0]?.quantity).toBe('1');
  expect(Object.keys(ticket ?? {})).not.toContain('total');
  const ticketPath = (action: string) =>
    kds + '/tickets/' + ticket?.id + '/' + action;
  expect(
    (
      await page.request.post(ticketPath('transition'), {
        headers: writeKey(),
        data: { expectedVersion: 1, target: 'new', reason: null },
      })
    ).status(),
  ).toBe(422);
  const early = await page.request.post(ticketPath('transition'), {
    headers: writeKey(),
    data: { expectedVersion: 1, target: 'ready', reason: null },
  });
  expect(early.status()).toBe(409);
  expect((await early.json()).code).toBe('INVALID_STATE');
  const staleTicket = await page.request.post(ticketPath('transition'), {
    headers: writeKey(),
    data: { expectedVersion: 9, target: 'accepted', reason: null },
  });
  expect((await staleTicket.json()).code).toBe('VERSION_CONFLICT');
  const orderState = await page.request.get(kds + '/orders/' + kitchenOrder, {
    headers,
  });
  expect((await orderState.json()).data.status).toBe('new');
  const feed = await page.request.get(kds + '/feed?after=0', { headers });
  expect(feed.status()).toBe(200);
  const feedBody = (await feed.json()).data;
  expect(feedBody.items.length).toBeGreaterThanOrEqual(1);
  expect(feedBody.latestSeq).toBeGreaterThanOrEqual(1);
  expect(
    (await page.request.get(kds + '/feed?after=-1', { headers })).status(),
  ).toBe(422);
  expect((await page.request.get(kds + '/metrics', { headers })).status()).toBe(
    200,
  );

  await page.goto('/kds');
  const board = page.locator('section[aria-labelledby="kds-title"]');
  await expect(
    board.getByRole('heading', { name: 'Cola de preparación' }),
  ).toBeVisible();
  await expect(board.getByText(/Última actualización/)).toBeVisible();
  await expect(board.getByText(ticket?.folio ?? '').first()).toBeVisible();
  const kdsAudit = await new AxeBuilder({ page })
    .include('section[aria-labelledby="kds-title"]')
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'])
    .analyze();
  expect(kdsAudit.violations).toEqual([]);
  await board
    .getByRole('button', { name: 'Aceptar ' + (ticket?.folio ?? '') })
    .click();
  await expect(board.getByText(/Listo: aceptar POS-/)).toBeVisible();
  const accepted = await page.request.post(ticketPath('transition'), {
    headers: writeKey(),
    data: { expectedVersion: 2, target: 'in_progress', reason: null },
  });
  expect(accepted.status()).toBe(200);
  expect((await accepted.json()).data.consumedReservations).toBe(1);
  const finished = await page.request.post(ticketPath('transition'), {
    headers: writeKey(),
    data: { expectedVersion: 3, target: 'ready', reason: null },
  });
  expect((await finished.json()).data.orderKitchenStatus).toBe('ready');

  const competitors = [await stockDraft(), await stockDraft()];
  const results = await Promise.all(
    competitors.map((id) =>
      page.request.post(confirmUrl(id), { headers: writeKey(), data: command }),
    ),
  );
  expect(results.map((response) => response.status()).sort()).toEqual([
    200, 409,
  ]);
  const conflict = results.find((response) => response.status() === 409);
  expect((await conflict?.json())?.code).toBe('STOCK_CONFLICT');
});
