import { expect, test } from '@playwright/test';

const api = process.env.SUPABASE_URL;
const apikey = process.env.SUPABASE_PUBLISHABLE_KEY;

test('creates catalog drafts and rejects a SKU already used by a product', async ({
  page,
  request,
}) => {
  test.skip(!api || !apikey, 'Requires isolated Supabase');
  test.setTimeout(60_000);
  const suffix = crypto.randomUUID().slice(0, 12);
  const email = `rd0501-${suffix}@example.test`;
  const password = 'Tavora-Catalog-Draft-2026!';
  const signup = await request.post(`${api}/auth/v1/signup`, {
    headers: { apikey: apikey! },
    data: { email, password },
  });
  expect(signup.status()).toBe(200);
  const auth = (await signup.json()) as { access_token: string };
  const onboard = await request.post(`${api}/rest/v1/rpc/onboard_company`, {
    headers: {
      apikey: apikey!,
      Authorization: `Bearer ${auth.access_token}`,
      'Content-Profile': 'api',
    },
    data: {
      p_request_id: crypto.randomUUID(),
      p_name: 'Café de catálogo',
      p_slug: `catalog-${suffix}`,
      p_branch_name: 'Centro',
      p_currency: 'MXN',
      p_timezone: 'America/Tijuana',
      p_cutoff: '04:00',
    },
  });
  expect(onboard.status()).toBe(200);
  const company = (await onboard.json()) as {
    tenantId: string;
    branchId: string;
  };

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
  await page.getByRole('link', { name: 'Abrir catálogo' }).click();
  const tabs = page.getByRole('navigation', { name: 'Catálogo' });
  const main = page.getByRole('main');
  const submit = main.getByRole('button', { name: 'Guardar borrador' });

  await tabs.getByRole('link', { name: 'Categorías' }).click();
  await expect(page).toHaveURL(/\/catalog\/categories$/);
  await main
    .getByRole('textbox', { name: 'Nombre', exact: true })
    .fill('Bebidas');
  await submit.click();
  await expect(main.getByRole('status')).toHaveText('Borrador guardado.');
  await expect(main.getByText('Bebidas · Borrador')).toBeVisible();

  await tabs.getByRole('link', { name: 'Productos' }).click();
  await expect(page).toHaveURL(/\/catalog\/products$/);
  await main
    .getByRole('textbox', { name: 'Nombre', exact: true })
    .fill('Latte');
  await main
    .getByRole('combobox', { name: 'Categoría', exact: true })
    .selectOption({ label: 'Bebidas' });
  await main.getByRole('textbox', { name: 'SKU' }).fill('latte');
  await submit.click();
  await expect(main.getByText('Latte · LATTE · Borrador')).toBeVisible();

  await tabs.getByRole('link', { name: 'Variantes' }).click();
  await expect(page).toHaveURL(/\/catalog\/variants$/);
  await main
    .getByRole('textbox', { name: 'Nombre', exact: true })
    .fill('Grande');
  await main
    .getByRole('combobox', { name: 'Producto', exact: true })
    .selectOption({ label: 'Latte · LATTE' });
  await main.getByRole('textbox', { name: 'SKU' }).fill('Latte');
  await submit.click();
  await expect(main.getByRole('alert')).toHaveText(
    'Ese SKU ya está reservado en esta empresa.',
  );
  await expect(
    main.getByRole('textbox', { name: 'Nombre', exact: true }),
  ).toHaveValue('Grande');
  await expect(
    main.getByRole('combobox', { name: 'Producto', exact: true }),
  ).not.toHaveValue('');
  await main.getByRole('textbox', { name: 'SKU' }).fill('latte-g');
  await submit.click();
  await expect(main.getByText('Grande · LATTE-G · Borrador')).toBeVisible();
  await page.reload();
  await expect(main.getByText('Grande · LATTE-G · Borrador')).toBeVisible();

  await main.getByRole('link', { name: 'Modificadores', exact: true }).click();
  await expect(page).toHaveURL(/\/catalog\/modifiers$/);
  const newGroup = main.getByRole('group', { name: 'Nuevo grupo' });
  await newGroup
    .getByRole('textbox', { name: 'Nombre del grupo' })
    .fill('Leche');
  await newGroup
    .getByRole('spinbutton', { name: 'Mínimo de selecciones' })
    .fill('1');
  await newGroup
    .getByRole('spinbutton', { name: 'Máximo de selecciones' })
    .fill('2');
  await newGroup.getByRole('button', { name: 'Guardar' }).click();
  await main.getByRole('link', { name: 'Leche', exact: true }).click();
  const newOption = main.getByRole('group', { name: 'Nueva opción' });
  await newOption
    .getByRole('textbox', { name: 'Nombre de la opción' })
    .fill('Avena');
  await newOption.getByRole('textbox', { name: 'Recargo' }).fill('8.25');
  await newOption.getByRole('button', { name: 'Guardar' }).click();
  await expect(
    main.getByText('Avena · 8.25 MXN', { exact: true }),
  ).toBeVisible();

  await main.getByRole('link', { name: 'Volver a Catálogo' }).click();
  await main.getByRole('link', { name: 'Precios y disponibilidad' }).click();
  await expect(page).toHaveURL(/\/catalog\/prices$/);
  await main
    .getByRole('link', { name: 'Grande · LATTE-G', exact: true })
    .click();
  const pricing = main.getByRole('group', { name: 'Programar precio' });
  await pricing.getByRole('textbox', { name: 'Importe' }).fill('55.50');
  await pricing.getByRole('button', { name: 'Programar', exact: true }).click();
  await expect(main.getByText(/55\.50 MXN · Empresa/)).toBeVisible();
  const availability = main.getByRole('group', {
    name: 'Programar disponibilidad',
  });
  await availability
    .getByRole('button', { name: 'Programar', exact: true })
    .click();
  await expect(main.getByText(/Punto de venta · Habilitado/)).toBeVisible();

  await main.getByRole('link', { name: 'Listas de precios' }).click();
  const newList = main.getByRole('group', { name: 'Nueva lista' });
  await newList
    .getByRole('textbox', { name: 'Nombre de la lista' })
    .fill('Promoción mañana');
  await newList.getByRole('spinbutton', { name: 'Prioridad' }).fill('20');
  await newList.getByRole('button', { name: 'Crear lista' }).click();
  await expect(
    main.getByText(/Promoción mañana · MXN · Prioridad 20/),
  ).toBeVisible();
  await main
    .getByRole('link', { name: 'Grande · LATTE-G', exact: true })
    .click();
  const listAssignment = main.getByRole('group', {
    name: 'Precio de lista en esta sucursal',
  });
  await listAssignment
    .getByRole('combobox', { name: 'Lista' })
    .selectOption({ label: 'Promoción mañana · MXN · Prioridad 20' });
  await listAssignment.getByRole('textbox', { name: 'Importe' }).fill('45.25');
  await listAssignment.getByRole('button', { name: 'Asignar precio' }).click();
  await expect(
    main.getByText('Promoción mañana · 45.25 MXN · Prioridad 20'),
  ).toBeVisible();
  await main
    .getByRole('link', { name: 'Volver a Precios y disponibilidad' })
    .click();
  await main.getByRole('link', { name: 'Volver a Variantes' }).click();
  await main.getByRole('link', { name: 'Publicación', exact: true }).click();
  await expect(page).toHaveURL(/\/catalog\/publication$/);
  const fiscal = main.getByRole('group', { name: 'Nueva regla fiscal' });
  await fiscal
    .getByRole('textbox', { name: 'Código fiscal interno' })
    .fill('DEMO-EXENTO');
  await fiscal
    .getByRole('textbox', { name: 'Nombre de la regla' })
    .fill('Regla de prueba');
  await fiscal
    .getByRole('textbox', { name: 'Jurisdicción' })
    .fill('Solo pruebas');
  await fiscal
    .getByRole('combobox', { name: 'Tratamiento' })
    .selectOption('exempt');
  await fiscal
    .getByRole('textbox', { name: 'Tasa en decimal (0 a 1)' })
    .fill('0');
  await fiscal
    .getByRole('combobox', { name: 'Incluida en el precio' })
    .selectOption('false');
  await fiscal.getByRole('button', { name: 'Guardar regla' }).click();
  await expect(main.getByRole('status')).toHaveText('Regla fiscal guardada.');
  await main
    .getByRole('link', { name: 'Grande · LATTE-G', exact: true })
    .click();
  const publication = main.getByRole('group', { name: 'Publicar variante' });
  await publication
    .getByRole('combobox', { name: 'Regla fiscal' })
    .selectOption({ label: 'Regla de prueba · DEMO-EXENTO · Solo pruebas' });
  await publication.getByRole('button', { name: 'Validar y publicar' }).click();
  await expect(main.getByRole('alert')).toHaveText(
    'Activa primero la categoría del producto.',
  );
  await main.getByRole('link', { name: 'Volver a Variantes' }).click();
  await tabs.getByRole('link', { name: 'Productos' }).click();
  await expect(page).toHaveURL(/\/catalog\/products$/);
  await main.getByText('Cambiar estado de Latte', { exact: true }).click();
  await main
    .getByRole('button', { name: 'Confirmar archivo de Latte' })
    .click();
  await expect(
    main.getByText('Latte · LATTE · Archivado', { exact: true }),
  ).toBeVisible();
});
