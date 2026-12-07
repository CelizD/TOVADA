import Link from 'next/link';
import { redirect } from 'next/navigation';
import { z } from 'zod';
import { activeAuth } from '../../../lib/auth';
import { currentBranchContext } from '../../../lib/branch-context';
import { catalogItem } from '../../../lib/catalog';
import { PriceRevisionForm } from './form';

export const dynamic = 'force-dynamic';

const variantRow = catalogItem.extend({ version: z.string() });
const priceRow = z.object({
  id: z.uuid(),
  branch_id: z.uuid().nullable(),
  currency: z.enum(['MXN', 'USD']),
  amount: z.string().nullable(),
  effective_at: z.string(),
});
const channels = {
  pos: 'Punto de venta',
  qr: 'Menú QR',
  web: 'Tienda web',
  delivery: 'Delivery',
} as const;
const availabilityRow = z.object({
  id: z.uuid(),
  channel: z.enum(['pos', 'qr', 'web', 'delivery']),
  enabled: z.boolean(),
  effective_at: z.string(),
});
const showDate = new Intl.DateTimeFormat('es-MX', {
  timeZone: 'UTC',
  dateStyle: 'medium',
  timeStyle: 'short',
});

export default async function PricesPage({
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
  const permission = (code: string) =>
    api.rpc('has_permission', {
      p_tenant_id: tenant,
      p_branch_id: branch,
      p_permission: code,
    });
  const [read, write, publish] = await Promise.all([
    permission('variants.read'),
    permission('variants.write'),
    permission('prices.publish'),
  ]);
  const params = await searchParams;
  const selection = z.uuid().safeParse(params.variant);
  const after = z.uuid().safeParse(params.after);
  const variants = api
    .from('my_catalog_variants')
    .select('id,name,sku,status,version')
    .eq('tenant_id', tenant)
    .neq('status', 'archived');
  let listing = api
    .from('my_catalog_variants')
    .select('id,name,sku,status,version')
    .eq('tenant_id', tenant)
    .neq('status', 'archived')
    .order('id')
    .limit(26);
  if (after.success) listing = listing.gt('id', after.data);
  const [rows, selected] = await Promise.all([
    read.data === true ? listing : null,
    read.data === true && selection.success
      ? variants.eq('id', selection.data).maybeSingle()
      : null,
  ]);
  const list = variantRow.array().safeParse(rows?.data);
  const item = variantRow.safeParse(selected?.data).data;
  const [priceResponse, availabilityResponse] = item
    ? await Promise.all([
        api
          .from('my_variant_prices')
          .select('id,branch_id,currency,amount,effective_at')
          .eq('tenant_id', tenant)
          .eq('variant_id', item.id)
          .or(`branch_id.is.null,branch_id.eq.${branch}`)
          .order('effective_at', { ascending: false })
          .order('id')
          .limit(30),
        api
          .from('my_variant_availability')
          .select('id,channel,enabled,effective_at')
          .eq('tenant_id', tenant)
          .eq('variant_id', item.id)
          .eq('branch_id', branch)
          .order('effective_at', { ascending: false })
          .order('id')
          .limit(30),
      ])
    : [null, null];
  const prices = priceRow.array().safeParse(priceResponse?.data);
  const availability = availabilityRow
    .array()
    .safeParse(availabilityResponse?.data);
  const from = new Date(Date.now() + 10 * 60_000).toISOString().slice(0, 16);

  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/catalog/variants">Volver a Variantes</Link>
      <h1>Precios y disponibilidad</h1>
      <Link className="underline" href="/catalog/price-lists">
        Listas de precios
      </Link>
      <p>
        {context.branch.tenant_name} · {context.branch.branch_name}
      </p>
      {read.error || write.error || publish.error ? (
        <p role="alert">No se pudieron consultar los permisos.</p>
      ) : read.data !== true ? (
        <p>No tienes permiso para consultar precios y disponibilidad.</p>
      ) : rows?.error || !list.success ? (
        <p role="alert">No se pudieron cargar las variantes.</p>
      ) : (
        <>
          {list.data.length > 0 ? (
            <ul className="grid gap-2">
              {list.data.slice(0, 25).map((v) => (
                <li key={v.id}>
                  <Link
                    className="underline"
                    href={`/catalog/prices?variant=${v.id}`}
                  >
                    {v.name} · {v.sku}
                  </Link>
                </li>
              ))}
            </ul>
          ) : (
            <p>No hay variantes en esta página.</p>
          )}
          {after.success && (
            <Link className="underline" href="/catalog/prices">
              Primera página
            </Link>
          )}
          {list.data.length > 25 && (
            <Link
              className="underline"
              href={`/catalog/prices?after=${list.data[24]?.id}`}
            >
              Siguiente página
            </Link>
          )}
          {selection.success && !item && (
            <p role="alert">Esa variante no está disponible.</p>
          )}
          {item && (
            <section key={item.id} className="space-y-4">
              <h2>
                {item.name} · {item.sku}
              </h2>
              <h3>Últimas revisiones de precio</h3>
              {priceResponse?.error || !prices.success ? (
                <p role="alert">No se pudo cargar el historial de precios.</p>
              ) : prices.data.length ? (
                <ul>
                  {prices.data.map((p) => (
                    <li key={p.id}>
                      {p.amount === null
                        ? 'Volver al precio base'
                        : `${p.amount.replace(/0{4}$/, '')} ${p.currency}`}{' '}
                      · {p.branch_id ? 'Sucursal' : 'Empresa'} ·{' '}
                      {showDate.format(new Date(p.effective_at))} UTC
                    </li>
                  ))}
                </ul>
              ) : (
                <p>Sin revisiones de precio.</p>
              )}
              <h3>Últimas revisiones por canal</h3>
              {availabilityResponse?.error || !availability.success ? (
                <p role="alert">
                  No se pudo cargar el historial de disponibilidad.
                </p>
              ) : availability.data.length ? (
                <ul>
                  {availability.data.map((v) => (
                    <li key={v.id}>
                      {channels[v.channel]} ·{' '}
                      {v.enabled ? 'Habilitado' : 'Deshabilitado'} ·{' '}
                      {showDate.format(new Date(v.effective_at))} UTC
                    </li>
                  ))}
                </ul>
              ) : (
                <p>Sin revisiones de disponibilidad.</p>
              )}
              {write.data === true && publish.data === true && (
                <PriceRevisionForm
                  target={{
                    tenant,
                    branch,
                    variant: item.id,
                    version: item.version,
                  }}
                  operation="price"
                  label="Programar precio"
                >
                  <label className="grid gap-1">
                    Alcance
                    <select className="rounded border p-2" name="scope">
                      <option value="base">Precio base de empresa</option>
                      <option value="branch">Precio de esta sucursal</option>
                      <option value="inherit">
                        Volver al precio base en esta sucursal
                      </option>
                    </select>
                  </label>
                  <label className="grid gap-1">
                    Importe
                    <input
                      className="rounded border p-2"
                      name="amount"
                      inputMode="decimal"
                      placeholder="0.00"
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
                    Inicio de vigencia (UTC)
                    <input
                      className="rounded border p-2"
                      type="datetime-local"
                      name="effective"
                      defaultValue={from}
                      required
                    />
                  </label>
                </PriceRevisionForm>
              )}
              {write.data === true && (
                <PriceRevisionForm
                  target={{
                    tenant,
                    branch,
                    variant: item.id,
                    version: item.version,
                  }}
                  operation="availability"
                  label="Programar disponibilidad"
                >
                  <label className="grid gap-1">
                    Canal
                    <select className="rounded border p-2" name="channel">
                      {Object.entries(channels).map(([key, label]) => (
                        <option key={key} value={key}>
                          {label}
                        </option>
                      ))}
                    </select>
                  </label>
                  <label className="grid gap-1">
                    Disponibilidad
                    <select className="rounded border p-2" name="enabled">
                      <option value="true">Habilitado</option>
                      <option value="false">Deshabilitado</option>
                    </select>
                  </label>
                  <label className="grid gap-1">
                    Inicio de vigencia (UTC)
                    <input
                      className="rounded border p-2"
                      type="datetime-local"
                      name="effective"
                      defaultValue={from}
                      required
                    />
                  </label>
                </PriceRevisionForm>
              )}
            </section>
          )}
        </>
      )}
    </main>
  );
}
