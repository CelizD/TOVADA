import type { activeAuth } from '../../lib/auth';
import { readShiftOverview } from '../../lib/cash-session';
import { readCurrentRates } from '../../lib/exchange-rate';
import { CashShiftPanel } from './cash-shift-panel';
import { ExchangeRatePanel } from './exchange-rate-panel';

type Auth = NonNullable<Awaited<ReturnType<typeof activeAuth>>>;

export async function CashShiftSection({
  auth,
  tenant,
  branch,
}: {
  auth: Auth;
  tenant: string;
  branch: string;
}) {
  const result = await readShiftOverview(auth.client.schema('api'), {
    p_tenant_id: tenant,
    p_branch_id: branch,
  });
  // Without cash.open or cash.close there is nothing to do here: stay out of the way.
  if (result.error === 'FORBIDDEN') return null;
  if (result.error)
    return <p role="alert">No se pudo consultar el turno de caja.</p>;
  const scope = { p_tenant_id: tenant, p_branch_id: branch };
  const [rates, post] = await Promise.all([
    readCurrentRates(auth.client.schema('api'), scope),
    auth.client.schema('api').rpc('has_permission', {
      ...scope,
      p_permission: 'finance.post',
    }),
  ]);
  return (
    <>
      <CashShiftPanel
        tenant={tenant}
        branch={branch}
        overview={result.data}
        storageKey={['tavora-shift', auth.user.id, tenant, branch].join(':')}
      />
      {rates.error === 'FORBIDDEN' ? null : rates.error ? (
        <p role="alert">No se pudo consultar la tasa de cambio.</p>
      ) : (
        <ExchangeRatePanel
          tenant={tenant}
          branch={branch}
          rates={rates.data}
          canPost={post.data === true}
        />
      )}
    </>
  );
}
