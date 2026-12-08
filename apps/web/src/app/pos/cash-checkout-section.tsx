import { formatMoney, parseMoney, quoteCart } from '@tavora/domain';
import { z } from 'zod';
import type { activeAuth } from '../../lib/auth';
import type { orderDetails } from '../../lib/pos-order';
import { CashCheckout } from './cash-checkout';

const checkout = z.object({
  paid: z.string().regex(/^[0-9]{1,14}\.[0-9]{2}$/),
  sessions: z.array(z.object({ id: z.uuid(), code: z.string().min(1) })),
});

export async function CashCheckoutSection({
  auth,
  tenant,
  branch,
  order,
}: {
  auth: NonNullable<Awaited<ReturnType<typeof activeAuth>>>;
  tenant: string;
  branch: string;
  order: Extract<z.infer<typeof orderDetails>, { status: 'confirmed' }>;
}) {
  const api = auth.client.schema('api');
  const scope = { p_tenant_id: tenant, p_branch_id: branch };
  const permission = await api.rpc('has_permission', {
    ...scope,
    p_permission: 'payments.capture',
  });
  if (permission.error)
    return <p role="alert">No se pudieron consultar los permisos de cobro.</p>;
  if (permission.data !== true) return null;
  const response = await api.rpc('pos_cash_checkout', {
    ...scope,
    p_order_id: order.id,
  });
  const state = checkout.safeParse(response.data);
  if (response.error || !state.success)
    return <p role="alert">No se pudo consultar el saldo del pedido.</p>;
  let outstanding: string;
  try {
    const total = quoteCart(order.currency, order.lines).total;
    const remaining =
      parseMoney(order.currency, total).minor -
      parseMoney(order.currency, state.data.paid).minor;
    if (remaining < 0n) throw new RangeError('Invalid balance');
    outstanding = formatMoney({ currency: order.currency, minor: remaining });
  } catch {
    return <p role="alert">No se pudo calcular el saldo pendiente.</p>;
  }
  return (
    <CashCheckout
      key={order.id + ':' + order.version}
      tenant={tenant}
      branch={branch}
      orderId={order.id}
      version={Number(order.version)}
      currency={order.currency}
      outstanding={outstanding}
      sessions={state.data.sessions}
      storageKey={['tavora-cash', auth.user.id, tenant, branch, order.id].join(
        ':',
      )}
    />
  );
}
