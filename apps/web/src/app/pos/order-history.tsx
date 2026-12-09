import { quoteCart } from '@tavora/domain';
import Link from 'next/link';
import { z } from 'zod';
import type { activeAuth } from '../../lib/auth';
import { orderDetails } from '../../lib/pos-order';
import { ConfirmOrder } from './confirm-order';
import { CashCheckoutSection } from './cash-checkout-section';
import { RefundSection } from './refund-section';

const orderSummary = z.object({
  id: z.uuid(),
  business_date: z.iso.date(),
  status: z.enum(['draft', 'confirmed']),
  folio: z.string().nullable(),
});

export async function PosOrderHistory({
  auth,
  tenant,
  branch,
  order,
}: {
  auth: NonNullable<Awaited<ReturnType<typeof activeAuth>>>;
  tenant: string;
  branch: string;
  order: string | undefined;
}) {
  const api = auth.client.schema('api');
  const scope = { p_tenant_id: tenant, p_branch_id: branch };
  const permission = await api.rpc('has_permission', {
    ...scope,
    p_permission: 'orders.read',
  });
  if (permission.error)
    return (
      <p role="alert">No se pudieron consultar los permisos de pedidos.</p>
    );
  if (permission.data !== true)
    return order === undefined ? null : (
      <p>El borrador no está disponible en esta sucursal.</p>
    );
  if (order !== undefined) {
    const id = z.uuid().safeParse(order);
    const response = id.success
      ? await api.rpc('pos_order_detail', { ...scope, p_order_id: id.data })
      : null;
    const draft = orderDetails.safeParse(response?.data);
    const access =
      draft.data?.status === 'draft'
        ? await Promise.all(
            ['orders.create', 'orders.confirm'].map((permission) =>
              api.rpc('has_permission', { ...scope, p_permission: permission }),
            ),
          )
        : [];
    const editable = access[0]?.data === true;
    const confirmable = editable && access[1]?.data === true;
    return (
      <section className="space-y-3">
        <Link className="underline" href="/pos">
          Volver a los pedidos recientes
        </Link>
        <h2>
          {draft.data?.status === 'confirmed'
            ? 'Pedido confirmado'
            : 'Pedido borrador'}
        </h2>
        {response?.error ? (
          <p role="alert">No se pudo consultar el borrador.</p>
        ) : !draft.success ? (
          <p>El borrador no está disponible en esta sucursal.</p>
        ) : (
          <>
            <DraftDetails draft={draft.data} />
            {draft.data.status === 'confirmed' && (
              <CashCheckoutSection
                auth={auth}
                tenant={tenant}
                branch={branch}
                order={draft.data}
              />
            )}
            {draft.data.status === 'confirmed' && (
              <RefundSection
                auth={auth}
                tenant={tenant}
                branch={branch}
                orderId={draft.data.id}
              />
            )}
            {confirmable && (
              <ConfirmOrder
                key={draft.data.id + ':' + draft.data.version}
                tenant={tenant}
                branch={branch}
                order={{ id: draft.data.id, version: draft.data.version }}
              />
            )}
            {editable && (
              <Link
                className="underline"
                href={'/pos?pedido=' + draft.data.id + '&editar=1'}
              >
                Editar borrador
              </Link>
            )}
          </>
        )}
      </section>
    );
  }

  const response = await api.rpc('pos_recent_orders', scope);
  const rows = orderSummary.array().safeParse(response.data);
  return (
    <section className="space-y-3">
      <h2>Pedidos recientes</h2>
      {response.error || !rows.success ? (
        <p role="alert">No se pudieron consultar los borradores.</p>
      ) : rows.data.length ? (
        <ul className="grid gap-2">
          {rows.data.map((row) => (
            <li key={row.id}>
              <Link className="underline" href={`/pos?pedido=${row.id}`}>
                {row.business_date} · {row.folio ?? row.id} ·{' '}
                {row.status === 'confirmed' ? 'Confirmado' : 'Borrador'}
              </Link>
            </li>
          ))}
        </ul>
      ) : (
        <p>La sucursal aún no tiene pedidos.</p>
      )}
    </section>
  );
}

function DraftDetails({ draft }: { draft: z.infer<typeof orderDetails> }) {
  let totals;
  try {
    totals = quoteCart(draft.currency, draft.lines);
  } catch {
    return <p role="alert">No se pudieron calcular los totales guardados.</p>;
  }
  return (
    <>
      <p>
        {draft.id} · {draft.businessDate} · Versión {draft.version}
      </p>
      {draft.status === 'confirmed' && <p>Folio {draft.folio}</p>}
      <ul aria-label="Partidas guardadas" className="grid gap-2">
        {draft.lines.map((line, index) => (
          <li key={line.id}>
            {line.name} × {line.quantity} · {totals.lines[index]?.total}{' '}
            {draft.currency}
            {line.modifiers.length > 0 && (
              <p>{line.modifiers.map(({ name }) => name).join(', ')}</p>
            )}
          </li>
        ))}
      </ul>
      <dl aria-label="Totales guardados">
        <dt>Subtotal</dt>
        <dd>
          {totals.subtotal} {draft.currency}
        </dd>
        <dt>Impuestos</dt>
        <dd>
          {totals.tax} {draft.currency}
        </dd>
        <dt>Total</dt>
        <dd>
          {totals.total} {draft.currency}
        </dd>
      </dl>
    </>
  );
}
