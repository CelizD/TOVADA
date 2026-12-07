import { quoteCart } from '@tavora/domain';
import Link from 'next/link';
import { z } from 'zod';
import type { activeAuth } from '../../lib/auth';
import { storedOrder } from '../../lib/pos-order';

const draftSummary = z.object({
  id: z.uuid(),
  business_date: z.iso.date(),
  status: z.literal('draft'),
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
      ? await api.rpc('pos_order_draft', { ...scope, p_order_id: id.data })
      : null;
    const draft = storedOrder.safeParse(response?.data);
    const editable =
      draft.success &&
      (
        await api.rpc('has_permission', {
          ...scope,
          p_permission: 'orders.create',
        })
      ).data === true;
    return (
      <section className="space-y-3">
        <Link className="underline" href="/pos">
          Volver a los borradores recientes
        </Link>
        <h2>Pedido borrador</h2>
        {response?.error ? (
          <p role="alert">No se pudo consultar el borrador.</p>
        ) : !draft.success ? (
          <p>El borrador no está disponible en esta sucursal.</p>
        ) : (
          <>
            <DraftDetails draft={draft.data} />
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

  const response = await api.rpc('pos_order_drafts', scope);
  const rows = draftSummary.array().safeParse(response.data);
  return (
    <section className="space-y-3">
      <h2>Pedidos borrador recientes</h2>
      {response.error || !rows.success ? (
        <p role="alert">No se pudieron consultar los borradores.</p>
      ) : rows.data.length ? (
        <ul className="grid gap-2">
          {rows.data.map((row) => (
            <li key={row.id}>
              <Link className="underline" href={`/pos?pedido=${row.id}`}>
                {row.business_date} · {row.id}
              </Link>
            </li>
          ))}
        </ul>
      ) : (
        <p>La sucursal aún no tiene pedidos borrador.</p>
      )}
    </section>
  );
}

function DraftDetails({ draft }: { draft: z.infer<typeof storedOrder> }) {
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
