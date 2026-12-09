import { createHash } from 'node:crypto';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import { z } from 'zod';
import { activeAuth } from '../../lib/auth';
import { currentBranchContext } from '../../lib/branch-context';
import type { DraftLine, PosProduct } from '../../lib/pos-cart';
import { storedOrder, type PosDraftEdit } from '../../lib/pos-order';
import { CashShiftSection } from './cash-shift-section';
import { DiningSection } from './dining-section';
import { PosCart } from './cart';
import { PosOrderHistory } from './order-history';

export const dynamic = 'force-dynamic';

const posRow = z.object({
  id: z.uuid(),
  product_id: z.uuid(),
  name: z.string(),
  sku: z.string(),
  currency: z.enum(['MXN', 'USD']),
  amount: z.string(),
});
const linkRow = z.object({ product_id: z.uuid(), group_id: z.uuid() });
const groupRow = z.object({
  id: z.uuid(),
  name: z.string(),
  min_select: z.number(),
  max_select: z.number(),
});
const optionRow = z.object({
  id: z.uuid(),
  group_id: z.uuid(),
  name: z.string(),
  price_delta: z.string(),
  currency: z.enum(['MXN', 'USD']),
});

export default async function PosPage({
  searchParams,
}: {
  searchParams: Promise<{
    after?: string;
    pedido?: string;
    editar?: string;
    buscar?: string;
  }>;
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
  const tenant = context.branch.tenant_id;
  const branch = context.branch.branch_id;
  const api = auth.client.schema('api');
  const claims = await auth.client.auth.getClaims();
  if (claims.error || claims.data?.claims.sub !== auth.user.id)
    redirect('/auth');
  const session = z.uuid().safeParse(claims.data.claims.session_id);
  if (!session.success) redirect('/auth');
  const contextDigest = createHash('sha256')
    .update(`${session.data}:${tenant}:${branch}`)
    .digest('hex');
  const params = await searchParams;
  if (params.pedido !== undefined && params.editar !== '1')
    return (
      <main className="foundation-page space-y-6" id="main-content">
        <h1>Punto de venta</h1>
        <p>
          {context.branch.tenant_name} · {context.branch.branch_name}
        </p>
        <PosOrderHistory
          auth={auth}
          tenant={tenant}
          branch={branch}
          order={params.pedido}
        />
      </main>
    );
  const after = z.uuid().safeParse(params.after);
  const query = z.string().trim().max(100).safeParse(params.buscar).data ?? '';
  const permission = await api.rpc('has_permission', {
    p_tenant_id: tenant,
    p_branch_id: branch,
    p_permission: 'orders.create',
  });
  let edit: PosDraftEdit | null = null;
  let originalLines: DraftLine[] = [];
  if (params.editar === '1') {
    const id = z.uuid().safeParse(params.pedido);
    const response =
      id.success && permission.data === true
        ? await api.rpc('pos_order_draft', {
            p_tenant_id: tenant,
            p_branch_id: branch,
            p_order_id: id.data,
          })
        : null;
    const draft = storedOrder.safeParse(response?.data);
    if (!draft.success) {
      return (
        <main className="foundation-page space-y-6" id="main-content">
          <Link href="/pos">Volver al punto de venta</Link>
          <h1>Punto de venta</h1>
          <p role="alert">El borrador no está disponible para edición.</p>
        </main>
      );
    }
    edit = { id: draft.data.id, version: draft.data.version };
    originalLines = draft.data.lines.map((line) => ({
      id: line.id,
      variantId: line.variantId,
      quantity: line.quantity,
      modifierIds: line.modifiers.map(({ id }) => id),
      label: line.name,
    }));
  }

  const storageKey =
    'tavora-pos:' +
    contextDigest +
    (edit ? ':' + edit.id + ':' + edit.version : '');
  function catalogHref(cursor?: string) {
    const options = new URLSearchParams();
    if (edit) {
      options.set('pedido', edit.id);
      options.set('editar', '1');
    }
    if (query) options.set('buscar', query);
    if (cursor) options.set('after', cursor);
    const qs = options.toString();
    return qs ? '/pos?' + qs : '/pos';
  }
  const raw =
    permission.data === true
      ? await api.rpc('pos_search_catalog', {
          p_tenant_id: tenant,
          p_branch_id: branch,
          p_after: after.data ?? null,
          p_query: query || null,
        })
      : null;
  const rows = posRow.array().safeParse(raw?.data);
  const records = rows.success ? rows.data.slice(0, 50) : [];
  async function loadSet<T>(
    schema: z.ZodType<T>,
    view: string,
    columns: string,
    filter: string,
    ids: string[],
  ) {
    if (!ids.length) return [];
    const data: T[] = [];
    for (let offset = 0; ; offset += 200) {
      const response = await api
        .from(view)
        .select(columns)
        .eq('tenant_id', tenant)
        .in(filter, ids)
        .order('id')
        .range(offset, offset + 199);
      const parsed = schema.array().safeParse(response.data);
      if (response.error || !parsed.success) return null;
      data.push(...parsed.data);
      if (parsed.data.length < 200) return data;
    }
  }
  const links = await loadSet(
    linkRow,
    'my_product_modifier_groups',
    'product_id,group_id',
    'product_id',
    [...new Set(records.map((row) => row.product_id))],
  );
  const related = [...new Set(links?.map((link) => link.group_id))];
  const [groups, options] = await Promise.all([
    loadSet(
      groupRow,
      'my_modifier_groups',
      'id,name,min_select,max_select',
      'id',
      related,
    ),
    loadSet(
      optionRow,
      'my_modifier_options',
      'id,group_id,name,price_delta,currency',
      'group_id',
      related,
    ),
  ]);
  const products: PosProduct[] = records.map((item) => ({
    id: item.id,
    name: item.name,
    sku: item.sku,
    currency: item.currency,
    amount: item.amount,
    groups: (links ?? [])
      .filter((link) => link.product_id === item.product_id)
      .flatMap((link) => {
        const group = groups?.find((current) => current.id === link.group_id);
        if (!group) return [];
        return [
          {
            id: group.id,
            name: group.name,
            minimum: group.min_select,
            maximum: group.max_select,
            options: (options ?? [])
              .filter(
                (option) =>
                  option.group_id === group.id &&
                  option.currency === item.currency,
              )
              .map((option) => ({
                id: option.id,
                name: option.name,
                amount: option.price_delta,
              })),
          },
        ];
      }),
  }));

  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/contexto">Cambiar empresa o sucursal</Link>
      <Link href="/kds">Cocina (KDS)</Link>
      <h1>Punto de venta</h1>
      <p>
        {context.branch.tenant_name} · {context.branch.branch_name}
      </p>
      {edit && (
        <Link
          className="inline-flex min-h-11 items-center"
          href={'/pos?pedido=' + edit.id}
        >
          Ver borrador guardado
        </Link>
      )}
      {permission.error ? (
        <p role="alert">No se pudieron consultar los permisos.</p>
      ) : permission.data !== true ? (
        <p>No tienes permiso para cotizar en esta sucursal.</p>
      ) : raw?.error || !rows.success || !links || !groups || !options ? (
        <p role="alert">No se pudo cargar el catálogo del punto de venta.</p>
      ) : (
        <>
          <PosCart
            key={storageKey}
            tenant={tenant}
            branch={branch}
            storageKey={storageKey}
            products={products}
            edit={edit}
            originalLines={originalLines}
            query={query}
            firstHref={after.success ? catalogHref() : null}
            nextHref={
              rows.data.length > 50 ? catalogHref(records.at(-1)?.id) : null
            }
          />
        </>
      )}
      {!edit && (
        <CashShiftSection auth={auth} tenant={tenant} branch={branch} />
      )}
      {!edit && <DiningSection auth={auth} tenant={tenant} branch={branch} />}
      {!edit && (
        <PosOrderHistory
          auth={auth}
          tenant={tenant}
          branch={branch}
          order={undefined}
        />
      )}
    </main>
  );
}
