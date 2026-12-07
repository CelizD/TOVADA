import Link from 'next/link';
import { redirect } from 'next/navigation';
import { z } from 'zod';
import { activeAuth } from '../../../lib/auth';
import { currentBranchContext } from '../../../lib/branch-context';
import { catalogItem } from '../../../lib/catalog';
import { ModifierForm } from './form';

export const dynamic = 'force-dynamic';

const groupRow = z.object({
  id: z.uuid(),
  name: z.string(),
  status: z.string(),
  version: z.string().regex(/^[1-9][0-9]*$/),
  min_select: z.number(),
  max_select: z.number(),
});
const optionRow = z.object({
  id: z.uuid(),
  name: z.string(),
  price_delta: z.string(),
  currency: z.enum(['MXN', 'USD']),
});
const exclusionRow = z.object({ option_id: z.uuid(), excluded_id: z.uuid() });
const assignmentRow = z.object({ product_id: z.uuid() });

export default async function ModifiersPage({
  searchParams,
}: {
  searchParams: Promise<{ group?: string; after?: string }>;
}) {
  const auth = await activeAuth('session', false);
  if (!auth) redirect('/auth');
  const assurance = await auth.client.auth.mfa.getAuthenticatorAssuranceLevel();
  if (
    assurance.error ||
    (assurance.data.nextLevel === 'aal2' &&
      assurance.data.currentLevel !== 'aal2')
  )
    redirect('/auth');
  const context = await currentBranchContext(auth);
  if (context.status !== 'selected') redirect('/contexto');
  const tenantId = context.branch.tenant_id;
  const api = auth.client.schema('api');
  const check = (suffix: 'read' | 'write') =>
    api.rpc('has_permission', {
      p_tenant_id: tenantId,
      p_permission: `modifier-groups.${suffix}`,
    });
  const [read, write] = await Promise.all([check('read'), check('write')]);
  const query = await searchParams;
  const selected = z.uuid().safeParse(query.group);
  const after = z.uuid().safeParse(query.after);
  const groupQuery = api
    .from('my_modifier_groups')
    .select()
    .eq('tenant_id', tenantId);
  let listQuery = api
    .from('my_modifier_groups')
    .select()
    .eq('tenant_id', tenantId)
    .order('id')
    .limit(26);
  if (after.success) listQuery = listQuery.gt('id', after.data);
  const [list, group] = await Promise.all([
    read.data === true ? listQuery : null,
    read.data === true && selected.success
      ? groupQuery.eq('id', selected.data).maybeSingle()
      : null,
  ]);
  const groups = groupRow.array().safeParse(list?.data);
  const active = groupRow.safeParse(group?.data).data;
  const editable = write.data === true && active?.status === 'draft';

  async function collect<T>(
    schema: z.ZodType<T>,
    view: string,
    columns: string,
    filter?: string,
  ) {
    const items: T[] = [];
    for (let offset = 0; ; offset += 200) {
      let query = api
        .from(view)
        .select(columns)
        .eq('tenant_id', tenantId)
        .order('id')
        .range(offset, offset + 199);
      if (filter && active) query = query.eq(filter, active.id);
      const result = await query;
      const rows = schema.array().safeParse(result.data);
      if (result.error || !rows.success) return null;
      items.push(...rows.data);
      if (rows.data.length < 200) return items;
    }
  }

  const [options, products, exclusions, assignments] = active
    ? await Promise.all([
        collect(
          optionRow,
          'my_modifier_options',
          'id,name,price_delta,currency',
          'group_id',
        ),
        collect(catalogItem, 'my_catalog_products', 'id,name,status,sku'),
        collect(
          exclusionRow,
          'my_modifier_exclusions',
          'option_id,excluded_id',
          'group_id',
        ),
        collect(
          assignmentRow,
          'my_product_modifier_groups',
          'product_id',
          'group_id',
        ),
      ])
    : [null, null, null, null];
  const optionName = (id: string) =>
    options?.find((item) => item.id === id)?.name ?? id;
  const productName = (id: string) =>
    products?.find((item) => item.id === id)?.name ?? 'Producto sin acceso';
  const availableProducts =
    products?.filter(
      (p) =>
        p.status !== 'archived' &&
        !assignments?.some((a) => a.product_id === p.id),
    ) ?? [];

  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/catalog/products">Volver a Catálogo</Link>
      <h1>Modificadores</h1>
      <p>{context.branch.tenant_name}</p>
      {read.error || write.error ? (
        <p role="alert">No se pudieron consultar los permisos.</p>
      ) : read.data !== true ? (
        <p>No tienes permiso para consultar modificadores.</p>
      ) : !groups.success || list?.error ? (
        <p role="alert">No se pudieron cargar los grupos.</p>
      ) : (
        <>
          {groups.data.length ? (
            <ul className="grid gap-2">
              {groups.data.slice(0, 25).map((item) => (
                <li key={item.id}>
                  <Link
                    className="underline"
                    href={`/catalog/modifiers?group=${item.id}`}
                  >
                    {item.name}
                  </Link>{' '}
                  · {item.min_select}–{item.max_select} selecciones
                </li>
              ))}
            </ul>
          ) : (
            <p>Todavía no hay grupos de modificadores.</p>
          )}
          {after.success && (
            <Link href="/catalog/modifiers" className="underline">
              Primera página
            </Link>
          )}
          {groups.data.length > 25 && (
            <Link
              href={`/catalog/modifiers?after=${groups.data[24]?.id}`}
              className="underline"
            >
              Siguiente página
            </Link>
          )}
          {write.data === true && (
            <ModifierForm
              tenantId={tenantId}
              group={null}
              operation="group"
              label="Nuevo grupo"
            >
              <label className="grid gap-1">
                Nombre del grupo
                <input
                  className="rounded border p-2"
                  name="name"
                  minLength={2}
                  maxLength={100}
                  required
                />
              </label>
              <label className="grid gap-1">
                Mínimo de selecciones
                <input
                  className="rounded border p-2"
                  name="min"
                  type="number"
                  min={0}
                  max={100}
                  defaultValue={0}
                  required
                />
              </label>
              <label className="grid gap-1">
                Máximo de selecciones
                <input
                  className="rounded border p-2"
                  name="max"
                  type="number"
                  min={1}
                  max={100}
                  defaultValue={1}
                  required
                />
              </label>
            </ModifierForm>
          )}
          {selected.success && !active && (
            <p role="alert">Ese grupo no está disponible.</p>
          )}
          {active && (
            <section className="space-y-4" key={active.id}>
              <h2>{active.name}</h2>
              {options && exclusions && assignments && products ? (
                <>
                  <h3>Opciones</h3>
                  {options.length ? (
                    <ul>
                      {options.map((o) => (
                        <li key={o.id}>
                          {o.name} · {o.price_delta.replace(/0{4}$/, '')}{' '}
                          {o.currency}
                        </li>
                      ))}
                    </ul>
                  ) : (
                    <p>Sin opciones.</p>
                  )}
                  <h3>Productos asignados</h3>
                  {assignments.length ? (
                    <ul>
                      {assignments.map((a) => (
                        <li key={a.product_id}>{productName(a.product_id)}</li>
                      ))}
                    </ul>
                  ) : (
                    <p>Sin productos asignados.</p>
                  )}
                  <h3>Exclusiones</h3>
                  {exclusions.length ? (
                    <ul>
                      {exclusions.map((e) => (
                        <li key={`${e.option_id}:${e.excluded_id}`}>
                          {optionName(e.option_id)} /{' '}
                          {optionName(e.excluded_id)}
                        </li>
                      ))}
                    </ul>
                  ) : (
                    <p>Sin exclusiones.</p>
                  )}
                  {editable && (
                    <>
                      <ModifierForm
                        tenantId={tenantId}
                        group={active}
                        operation="option"
                        label="Nueva opción"
                      >
                        <label className="grid gap-1">
                          Nombre de la opción
                          <input
                            className="rounded border p-2"
                            name="name"
                            minLength={2}
                            maxLength={100}
                            required
                          />
                        </label>
                        <label className="grid gap-1">
                          Recargo
                          <input
                            className="rounded border p-2"
                            name="delta"
                            inputMode="decimal"
                            defaultValue="0.00"
                            required
                          />
                        </label>
                        <label className="grid gap-1">
                          Moneda
                          <select
                            className="rounded border p-2"
                            name="currency"
                          >
                            <option value="MXN">MXN</option>
                            <option value="USD">USD</option>
                          </select>
                        </label>
                      </ModifierForm>
                      {availableProducts.length > 0 && (
                        <ModifierForm
                          tenantId={tenantId}
                          group={active}
                          operation="assign"
                          label="Asignar a producto"
                        >
                          <label className="grid gap-1">
                            Producto
                            <select
                              className="rounded border p-2"
                              name="first"
                              required
                            >
                              <option value="">Selecciona un producto</option>
                              {availableProducts.map((x) => (
                                <option key={x.id} value={x.id}>
                                  {x.name} · {x.sku}
                                </option>
                              ))}
                            </select>
                          </label>
                        </ModifierForm>
                      )}
                      {options.length > 1 && (
                        <ModifierForm
                          tenantId={tenantId}
                          group={active}
                          operation="exclude"
                          label="Crear exclusión"
                        >
                          {(['first', 'second'] as const).map((field) => (
                            <label key={field} className="grid gap-1">
                              {field === 'first'
                                ? 'Primera opción'
                                : 'Segunda opción'}
                              <select
                                className="rounded border p-2"
                                name={field}
                                required
                              >
                                <option value="">Selecciona una opción</option>
                                {options.map((x) => (
                                  <option key={x.id} value={x.id}>
                                    {x.name}
                                  </option>
                                ))}
                              </select>
                            </label>
                          ))}
                        </ModifierForm>
                      )}
                    </>
                  )}
                </>
              ) : (
                <p role="alert">
                  No se pudieron cargar los detalles del grupo.
                </p>
              )}
            </section>
          )}
        </>
      )}
    </main>
  );
}
