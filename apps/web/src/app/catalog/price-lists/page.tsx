import Link from 'next/link';
import { redirect } from 'next/navigation';
import { z } from 'zod';
import { activeAuth } from '../../../lib/auth';
import { currentBranchContext } from '../../../lib/branch-context';
import { catalogItem } from '../../../lib/catalog';
import { PriceListForm } from './form';

export const dynamic = 'force-dynamic';

const variantRow = catalogItem.extend({ version: z.string() });
const listRow = z.object({
  id: z.uuid(),
  name: z.string(),
  priority: z.number(),
  currency: z.enum(['MXN', 'USD']),
  valid_from: z.string(),
  valid_to: z.string().nullable(),
});
const priceRow = listRow.extend({
  price_list_id: z.uuid(),
  amount: z.string(),
});
const showDate = new Intl.DateTimeFormat('es-MX', {
  timeZone: 'UTC',
  dateStyle: 'medium',
  timeStyle: 'short',
});

export default async function PriceListsPage({
  searchParams,
}: {
  searchParams: Promise<{ variant?: string; after?: string }>;
}) {
  const auth = await activeAuth('session', false);
  if (!auth) redirect('/auth');
  const mfa = await auth.client.auth.mfa.getAuthenticatorAssuranceLevel();
  if (
    mfa.error ||
    (mfa.data.nextLevel === 'aal2' && mfa.data.currentLevel !== 'aal2')
  )
    redirect('/auth');
  const context = await currentBranchContext(auth);
  if (context.status !== 'selected') redirect('/contexto');
  const tenant = context.branch.tenant_id;
  const branch = context.branch.branch_id;
  const api = auth.client.schema('api');
  const permission = (code: string, branchId?: string) =>
    api.rpc('has_permission', {
      p_tenant_id: tenant,
      p_branch_id: branchId ?? null,
      p_permission: code,
    });
  const [read, listCreate, assign, write] = await Promise.all([
    permission('variants.read'),
    permission('prices.publish'),
    permission('prices.publish', branch),
    permission('variants.write', branch),
  ]);
  const parameters = await searchParams;
  const chosen = z.uuid().safeParse(parameters.variant);
  const after = z.uuid().safeParse(parameters.after);
  let variantsQuery = api
    .from('my_catalog_variants')
    .select('id,name,sku,status,version')
    .eq('tenant_id', tenant)
    .neq('status', 'archived')
    .order('id')
    .limit(26);
  if (after.success) variantsQuery = variantsQuery.gt('id', after.data);
  const now = new Date();
  async function loadLists() {
    const list: z.infer<typeof listRow>[] = [];
    for (let offset = 0; ; offset += 200) {
      const result = await api
        .from('my_price_lists')
        .select()
        .eq('tenant_id', tenant)
        .gte('valid_from', now.toISOString())
        .order('id')
        .range(offset, offset + 199);
      const rows = listRow.array().safeParse(result.data);
      if (result.error || !rows.success) return null;
      list.push(...rows.data);
      if (rows.data.length < 200) return list;
    }
  }
  const [listing, selected, lists] = await Promise.all([
    read.data === true ? variantsQuery : null,
    read.data === true && chosen.success
      ? api
          .from('my_catalog_variants')
          .select('id,name,sku,status,version')
          .eq('tenant_id', tenant)
          .eq('id', chosen.data)
          .neq('status', 'archived')
          .maybeSingle()
      : null,
    read.data === true ? loadLists() : null,
  ]);
  const variants = variantRow.array().safeParse(listing?.data);
  const variant = variantRow.safeParse(selected?.data).data;
  const assignments = variant
    ? await api
        .from('my_branch_list_prices')
        .select()
        .eq('tenant_id', tenant)
        .eq('branch_id', branch)
        .eq('variant_id', variant.id)
        .order('valid_from', { ascending: false })
        .order('id')
        .limit(30)
    : null;
  const assigned = priceRow.array().safeParse(assignments?.data);
  const from = new Date(now.getTime() + 15 * 60_000).toISOString().slice(0, 16);
  const available =
    lists?.filter(
      (l) =>
        !(
          assigned.success &&
          assigned.data.some((a) => a.price_list_id === l.id)
        ),
    ) ?? [];

  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/catalog/prices">Volver a Precios y disponibilidad</Link>
      <h1>Listas de precios</h1>
      <p>
        {context.branch.tenant_name} · {context.branch.branch_name}
      </p>
      {read.error || listCreate.error || assign.error || write.error ? (
        <p role="alert">No se pudieron consultar los permisos.</p>
      ) : read.data !== true ? (
        <p>No tienes permiso para consultar las listas.</p>
      ) : (
        <>
          {listCreate.data === true && (
            <PriceListForm
              target={{ tenant, branch, variant: null }}
              operation="list"
              label="Nueva lista"
            >
              <label className="grid gap-1">
                Nombre de la lista
                <input
                  className="rounded border p-2"
                  name="name"
                  minLength={2}
                  maxLength={100}
                  required
                />
              </label>
              <label className="grid gap-1">
                Moneda
                <select className="rounded border p-2" name="currency">
                  <option value="MXN">MXN</option>
                  <option value="USD">USD</option>
                </select>
              </label>
              <label className="grid gap-1">
                Prioridad
                <input
                  className="rounded border p-2"
                  name="priority"
                  type="number"
                  min={1}
                  max={100}
                  required
                />
              </label>
              <label className="grid gap-1">
                Inicio de vigencia (UTC)
                <input
                  className="rounded border p-2"
                  type="datetime-local"
                  name="from"
                  defaultValue={from}
                  required
                />
              </label>
              <label className="grid gap-1">
                Fin de vigencia (UTC, opcional)
                <input
                  className="rounded border p-2"
                  type="datetime-local"
                  name="to"
                />
              </label>
            </PriceListForm>
          )}
          <h2>Listas por iniciar</h2>
          {lists === null ? (
            <p role="alert">No se pudieron consultar las listas.</p>
          ) : lists.length === 0 ? (
            <p>No hay listas por iniciar.</p>
          ) : (
            <ul>
              {lists.map((item) => (
                <li key={item.id}>
                  {item.name} · {item.currency} · Prioridad {item.priority} ·{' '}
                  {showDate.format(new Date(item.valid_from))} UTC
                </li>
              ))}
            </ul>
          )}
          <h2>Selecciona una variante</h2>
          {!variants.success || listing?.error ? (
            <p role="alert">No se pudo cargar la lista de variantes.</p>
          ) : (
            <>
              {variants.data.length > 0 ? (
                <ul>
                  {variants.data.slice(0, 25).map((item) => (
                    <li key={item.id}>
                      <Link
                        className="underline"
                        href={`/catalog/price-lists?variant=${item.id}`}
                      >
                        {item.name} · {item.sku}
                      </Link>
                    </li>
                  ))}
                </ul>
              ) : (
                <p>No hay variantes en esta página.</p>
              )}
              {after.success && (
                <Link href="/catalog/price-lists" className="underline">
                  Primera página
                </Link>
              )}
              {variants.data.length > 25 && (
                <Link
                  href={`/catalog/price-lists?after=${variants.data[24]?.id}`}
                  className="underline"
                >
                  Siguiente página
                </Link>
              )}
            </>
          )}
          {chosen.success && !variant && (
            <p role="alert">Esa variante no está disponible.</p>
          )}
          {variant && (
            <section key={variant.id} className="space-y-3">
              <h2>
                {variant.name} · {variant.sku}
              </h2>
              {!assigned.success || assignments?.error ? (
                <p role="alert">
                  No se pudieron consultar los precios asignados.
                </p>
              ) : assigned.data.length ? (
                <ul>
                  {assigned.data.map((a) => (
                    <li key={a.id}>
                      {a.name} · {a.amount.replace(/0{4}$/, '')} {a.currency} ·
                      Prioridad {a.priority}
                    </li>
                  ))}
                </ul>
              ) : (
                <p>Sin precios de lista para esta variante y sucursal.</p>
              )}
              {assign.data === true &&
                write.data === true &&
                available.length > 0 && (
                  <PriceListForm
                    target={{ tenant, branch, variant }}
                    operation="assign"
                    label="Precio de lista en esta sucursal"
                  >
                    <label className="grid gap-1">
                      Lista
                      <select
                        className="rounded border p-2"
                        name="listId"
                        required
                      >
                        <option value="">Selecciona una lista</option>
                        {available.map((item) => (
                          <option key={item.id} value={item.id}>
                            {item.name} · {item.currency} · Prioridad{' '}
                            {item.priority}
                          </option>
                        ))}
                      </select>
                    </label>
                    <label className="grid gap-1">
                      Importe
                      <input
                        className="rounded border p-2"
                        name="amount"
                        inputMode="decimal"
                        required
                      />
                    </label>
                  </PriceListForm>
                )}
            </section>
          )}
        </>
      )}
    </main>
  );
}
