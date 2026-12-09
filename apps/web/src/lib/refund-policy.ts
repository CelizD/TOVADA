import type { ErrorCode } from '@tavora/contracts';
import { z } from 'zod';
import type { activeAuth } from './auth';

type RefundApi = ReturnType<
  NonNullable<Awaited<ReturnType<typeof activeAuth>>>['client']['schema']
>;
type Scope = { p_tenant_id: string; p_branch_id: string };

const time = z.iso.datetime({ offset: true });
const amount = z.string().regex(/^[0-9]{1,14}(?:\.[0-9]{1,2})?$/);

export const refundPolicyCommand = z.strictObject({
  currency: z.enum(['MXN', 'USD']),
  autoApproveUpTo: amount,
  expiresAfterHours: z.number().int().min(1).max(720).nullable(),
});

const stored = z.object({
  policyId: z.uuid(),
  currency: z.enum(['MXN', 'USD']),
  autoApproveUpTo: z.string().regex(/^[0-9]+\.[0-9]{2}$/),
  expiresAfterHours: z.number().int().min(1).max(720).nullable(),
  effectiveFrom: time,
});
const current = z
  .object({
    currency: z.enum(['MXN', 'USD']),
    autoApproveUpTo: z.string().regex(/^[0-9]+\.[0-9]{2}$/),
    expiresAfterHours: z.number().int().min(1).max(720).nullable(),
    effectiveFrom: time,
  })
  .array();
export type RefundPolicies = z.infer<typeof current>;

export function refundPolicyError(error: {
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

export async function setRefundPolicy(
  api: RefundApi,
  scope: Scope,
  command: z.infer<typeof refundPolicyCommand>,
) {
  const { data, error } = await api.rpc('set_refund_policy', {
    ...scope,
    p_currency: command.currency,
    p_auto_approve_up_to: command.autoApproveUpTo,
    p_expires_after_hours: command.expiresAfterHours,
  });
  if (error) return { error: refundPolicyError(error) };
  const parsed = stored.safeParse(data);
  if (!parsed.success || parsed.data.currency !== command.currency)
    return unavailable;
  return { data: parsed.data };
}

export async function readRefundPolicies(api: RefundApi, scope: Scope) {
  const { data, error } = await api.rpc('current_refund_policies', scope);
  if (error) return { error: refundPolicyError(error) };
  const parsed = current.safeParse(data);
  return parsed.success ? { data: parsed.data } : unavailable;
}

/** Best effort: an expiry failure must never block reading the panel. */
export async function expireStaleRefunds(api: RefundApi, scope: Scope) {
  const { data, error } = await api.rpc('expire_stale_refunds', scope);
  if (error) return { error: refundPolicyError(error) };
  const parsed = z.number().int().min(0).safeParse(data);
  return parsed.success ? { data: parsed.data } : unavailable;
}
