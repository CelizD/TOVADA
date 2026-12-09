import Link from 'next/link';
import type { activeAuth } from '../../lib/auth';
import { refundOverview } from '../../lib/refund-overview';
import { RefundPanel } from './refund-panel';

type Auth = NonNullable<Awaited<ReturnType<typeof activeAuth>>>;

export async function RefundSection({
  auth,
  tenant,
  branch,
  orderId,
}: {
  auth: Auth;
  tenant: string;
  branch: string;
  orderId: string;
}) {
  const api = auth.client.schema('api');
  const scope = { p_tenant_id: tenant, p_branch_id: branch };
  const assurance = await auth.client.auth.mfa.getAuthenticatorAssuranceLevel();
  const stepUp =
    !assurance.error &&
    assurance.data.nextLevel === 'aal2' &&
    assurance.data.currentLevel !== 'aal2'
      ? '/auth?next=' + encodeURIComponent('/pos?pedido=' + orderId)
      : null;
  const notice = stepUp && (
    <p role="status">
      Para aprobar o entregar devoluciones{' '}
      <Link className="underline" href={stepUp}>
        verifica tu segundo factor
      </Link>
      .
    </p>
  );

  // Stale requests are cancelled before reading; a failure here never blocks the panel.
  await api.rpc('expire_stale_refunds', scope);
  const response = await api.rpc('order_cash_refund_overview', {
    ...scope,
    p_order_id: orderId,
  });
  if (response.error) {
    if (response.error.code === '42501') return notice || null;
    return <p role="alert">No se pudo consultar las devoluciones.</p>;
  }
  const overview = refundOverview.safeParse(response.data);
  if (!overview.success || overview.data.orderId !== orderId)
    return <p role="alert">No se pudo consultar las devoluciones.</p>;
  if (overview.data.payments.length === 0) return null;

  const allowed = async (
    permission: 'refunds.request' | 'refunds.approve' | 'refunds.execute',
  ) => {
    const access = await api.rpc('has_permission', {
      ...scope,
      p_permission: permission,
    });
    return access.data === true;
  };
  const request = await allowed('refunds.request');
  const approve = await allowed('refunds.approve');
  const execute = await allowed('refunds.execute');
  return (
    <>
      <RefundPanel
        tenant={tenant}
        branch={branch}
        overview={overview.data}
        can={{ request, approve, execute }}
        storageKey={[
          'tavora-refund',
          auth.user.id,
          tenant,
          branch,
          orderId,
        ].join(':')}
      />
      {notice}
    </>
  );
}
