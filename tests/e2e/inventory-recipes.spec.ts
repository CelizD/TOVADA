import AxeBuilder from '@axe-core/playwright';
import { expect, test } from '@playwright/test';
import type { Page } from '@playwright/test';

const api = process.env.SUPABASE_URL;
const apikey = process.env.SUPABASE_PUBLISHABLE_KEY;
const wcagTags = [
  'wcag2a',
  'wcag2aa',
  'wcag21a',
  'wcag21aa',
  'wcag22a',
  'wcag22aa',
];

async function audit(page: Page) {
  const results = await new AxeBuilder({ page }).withTags(wcagTags).analyze();
  expect(
    results.violations,
    JSON.stringify(results.violations, null, 2),
  ).toEqual([]);
}

test('creates, edits, publishes and produces a recipe from the screens', async ({
  page,
  request,
}) => {
  test.skip(!api || !apikey, 'Requires isolated Supabase');
  test.setTimeout(180_000);
  const suffix = crypto.randomUUID().slice(0, 12);
  const email = `recipes-${suffix}@example.test`;
  const password = 'Tavora-Recipes-2026!';
  const signup = await request.post(`${api}/auth/v1/signup`, {
    headers: { apikey: apikey! },
    data: { email, password },
  });
  expect(signup.status()).toBe(200);
  const auth = (await signup.json()) as { access_token: string };
  async function rpc(command: string, data: Record<string, unknown>) {
    const response = await request.post(`${api}/rest/v1/rpc/${command}`, {
      headers: {
        apikey: apikey!,
        Authorization: `Bearer ${auth.access_token}`,
        'Content-Profile': 'api',
      },
      data,
    });
    expect(response.status(), await response.text()).toBe(200);
    return (await response.json()) as Record<string, string>;
  }
  const company = (await rpc('onboard_company', {
    p_request_id: crypto.randomUUID(),
    p_name: 'Cocina de recetas',
    p_slug: `recipes-${suffix}`,
    p_branch_name: 'Centro',
    p_currency: 'MXN',
    p_timezone: 'America/Tijuana',
    p_cutoff: '04:00',
  })) as unknown as { tenantId: string; branchId: string };
  const scope = {
    p_tenant_id: company.tenantId,
    p_branch_id: company.branchId,
  };
  const op = () => ({ p_operation_id: crypto.randomUUID() });

  // Synthetic stock through the same commands the screens use: 50 kg of flour at 2.00 and an empty dough balance.
  const warehouse = await rpc('create_warehouse', {
    ...scope,
    p_code: 'COC-E2E',
    p_name: 'Cocina E2E',
    p_kind: 'kitchen',
    p_manager_id: null,
    ...op(),
  });
  const flour = await rpc('create_stock_item', {
    ...scope,
    p_sku: 'HAR-E2E',
    p_name: 'Harina E2E',
    p_unit_code: 'kg',
    p_kind: 'ingredient',
    p_track_lots: false,
    ...op(),
  });
  const dough = await rpc('create_stock_item', {
    ...scope,
    p_sku: 'MAS-E2E',
    p_name: 'Masa E2E',
    p_unit_code: 'kg',
    p_kind: 'finished',
    p_track_lots: false,
    ...op(),
  });
  const flourBalance = await rpc('open_stock_balance', {
    ...scope,
    p_warehouse_id: warehouse.warehouseId,
    p_item_id: flour.itemId,
    p_lot_id: null,
    ...op(),
  });
  await rpc('open_stock_balance', {
    ...scope,
    p_warehouse_id: warehouse.warehouseId,
    p_item_id: dough.itemId,
    p_lot_id: null,
    ...op(),
  });
  await rpc('receive_stock', {
    ...scope,
    p_balance_id: flourBalance.balanceId,
    p_qty: '50',
    p_unit_cost: '2.00',
    p_reason: 'Existencia sintética E2E',
    ...op(),
  });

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
    'Cocina de recetas',
  );

  // Recipes: empty state, then create, edit the draft, see the cost and publish.
  await page.goto('/inventory/recetas');
  await expect(
    page.getByRole('heading', { name: 'Recetas', exact: true }),
  ).toBeVisible();
  await expect(page.getByText('Todavía no hay recetas.')).toBeVisible();
  await audit(page);

  await page.getByLabel('Nombre de la receta').fill('Masa E2E');
  await page
    .getByLabel('Artículo que produce')
    .selectOption({ label: 'MAS-E2E — Masa E2E' });
  await page.getByLabel('Rendimiento inicial').fill('10');
  await page.getByRole('button', { name: 'Crear receta' }).click();
  await expect(
    page.getByText('Receta creada con su primer borrador.'),
  ).toBeVisible();
  await page
    .getByRole('button', { name: 'Ver borrador 1 de Masa E2E' })
    .click();
  await expect(
    page.getByRole('heading', { name: /Masa E2E · revisión 1 \(borrador\)/ }),
  ).toBeVisible();

  await page.getByRole('button', { name: 'Agregar ingrediente' }).click();
  // A line without an article is reported and nothing is sent.
  await page.getByRole('button', { name: 'Guardar borrador' }).click();
  await expect(
    page.getByText('Ingrediente 1: elige un artículo.'),
  ).toBeVisible();
  await page
    .getByLabel('Artículo del ingrediente 1')
    .selectOption({ label: 'HAR-E2E — Harina E2E' });
  await page.getByLabel('Cantidad neta 1').fill('6');
  await page.getByRole('button', { name: 'Guardar borrador' }).click();
  await expect(page.getByText(/Borrador guardado\./)).toBeVisible();
  await expect(page.getByText(/Costo teórico total 12/)).toBeVisible();
  await audit(page);

  await page.getByRole('button', { name: 'Publicar borrador' }).click();
  await expect(page.getByText(/Receta publicada\./)).toBeVisible();
  await page.reload();
  await expect(
    page.getByRole('button', { name: 'Ver revisión 1 de Masa E2E' }),
  ).toBeVisible();
  await audit(page);

  // Production: needs the dough balance, registers one batch and shows it in the history.
  await page.goto('/inventory/produccion');
  await expect(
    page.getByRole('heading', { name: 'Producción', exact: true }),
  ).toBeVisible();
  await expect(
    page.getByText('Todavía no hay producciones registradas.'),
  ).toBeVisible();
  await audit(page);
  await page.getByLabel('Receta publicada').selectOption({ label: 'Masa E2E' });
  await page
    .getByLabel('Almacén de insumos')
    .selectOption({ label: 'Cocina E2E (COC-E2E)' });
  await page
    .getByLabel('Existencia que recibe lo producido')
    .selectOption({ index: 1 });
  await page.getByLabel('Tandas').fill('1');
  await page.getByRole('button', { name: 'Registrar producción' }).click();
  await expect(
    page.getByText(/Producción registrada con costo completo\./),
  ).toBeVisible();
  await page.reload();
  const history = page.getByRole('table', { name: 'Historial de producción' });
  await expect(history.getByText('Masa E2E (MAS-E2E)')).toBeVisible();
  await expect(
    history.getByRole('cell', { name: '10', exact: true }),
  ).toBeVisible();
  await audit(page);

  await page.setViewportSize({ width: 375, height: 812 });
  await audit(page);
  await page.goto('/inventory/recetas');
  await audit(page);
});
