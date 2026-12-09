import type { activeAuth } from '../../lib/auth';
import {
  readCashReconciliation,
  readCloseReasonPolicies,
} from '../../lib/cash-reconciliation';
import { readShiftOverview } from '../../lib/cash-session';
import { readCurrentRates } from '../../lib/exchange-rate';
import { CashControlPanel } from './cash-control-panel';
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
  const api = auth.client.schema('api');
  const [rates, policies, reconciliation, post] = await Promise.all([
    readCurrentRates(api, scope),
    readCloseReasonPolicies(api, scope),
    readCashReconciliation(api, scope),
    api.rpc('has_permission', {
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
      {policies.error === 'FORBIDDEN' &&
      reconciliation.error === 'FORBIDDEN' ? null : policies.error &&
        policies.error !== 'FORBIDDEN' ? (
        <p role="alert">No se pudo consultar el control de caja.</p>
      ) : (
        <CashControlPanel
          tenant={tenant}
          branch={branch}
          policies={policies.error ? null : policies.data}
          reconciliation={reconciliation.error ? null : reconciliation.data}
          canSetPolicy={post.data === true}
        />
      )}
    </>
  );
}
