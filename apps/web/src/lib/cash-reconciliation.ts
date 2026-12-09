import type { ErrorCode } from '@tavora/contracts';
import { z } from 'zod';
import type { activeAuth } from './auth';

type CashApi = ReturnType<
  NonNullable<Awaited<ReturnType<typeof activeAuth>>>['client']['schema']
>;
type Scope = { p_tenant_id: string; p_branch_id: string };

const time = z.iso.datetime({ offset: true });
const money = z.string().regex(/^-?[0-9]{1,14}\.[0-9]{2}$/);

export const closePolicyCommand = z.strictObject({
  currency: z.enum(['MXN', 'USD']),
  reasonRequiredAbove: z.string().regex(/^[0-9]{1,14}(?:\.[0-9]{1,2})?$/),
});

const policy = z.object({
  currency: z.enum(['MXN', 'USD']),
  reasonRequiredAbove: z.string().regex(/^[0-9]+\.[0-9]{2}$/),
  effectiveFrom: time,
});
const storedPolicy = policy.extend({ policyId: z.uuid() });
const policies = policy.array();
export type CloseReasonPolicies = z.infer<typeof policies>;
const reconciliation = z
  .object({
    sessionId: z.uuid(),
    businessDate: z.iso.date(),
    status: z.enum(['open', 'closed']),
    currency: z.enum(['MXN', 'USD']),
    subledger: money,
    ledger: money,
    difference: money,
    reconciled: z.boolean(),
  })
  .array();
export type CashReconciliation = z.infer<typeof reconciliation>;

export function cashFinanceError(error: {
  code: string;
  message: string;
}): ErrorCode {
  switch (error.code) {
    case '42501':
      return 'FORBIDDEN';
    case 'PT422':
      return 'VALIDATION_FAILED';
    case 'PT409':
      return 'INVALID_STATE';
    default:
      return 'DEPENDENCY_UNAVAILABLE';
  }
}

const unavailable = { error: 'DEPENDENCY_UNAVAILABLE' as const };

export async function setCloseReasonPolicy(
  api: CashApi,
  scope: Scope,
  command: z.infer<typeof closePolicyCommand>,
) {
  const { data, error } = await api.rpc('set_cash_close_policy', {
    ...scope,
    p_currency: command.currency,
    p_reason_required_above: command.reasonRequiredAbove,
  });
  if (error) return { error: cashFinanceError(error) };
  const parsed = storedPolicy.safeParse(data);
  if (!parsed.success || parsed.data.currency !== command.currency)
    return unavailable;
  return { data: parsed.data };
}

export async function readCloseReasonPolicies(api: CashApi, scope: Scope) {
  const { data, error } = await api.rpc('current_cash_close_policies', scope);
  if (error) return { error: cashFinanceError(error) };
  const parsed = policies.safeParse(data);
  return parsed.success ? { data: parsed.data } : unavailable;
}

export async function readCashReconciliation(api: CashApi, scope: Scope) {
  const { data, error } = await api.rpc('cash_reconciliation', scope);
  if (error) return { error: cashFinanceError(error) };
  const parsed = reconciliation.safeParse(data);
  return parsed.success ? { data: parsed.data } : unavailable;
}
