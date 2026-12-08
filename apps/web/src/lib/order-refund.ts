import type { ErrorCode } from '@tavora/contracts';
import { z } from 'zod';
import type { activeAuth } from './auth';

type RefundApi = ReturnType<
  NonNullable<Awaited<ReturnType<typeof activeAuth>>>['client']['schema']
>;
type Scope = { p_tenant_id: string; p_branch_id: string };

const money = z.string().regex(/^[0-9]{1,14}(?:\.[0-9]{1,2})?$/);
const outMoney = z.string().regex(/^[0-9]{1,14}\.[0-9]{2}$/);
const currency = z.enum(['MXN', 'USD']);
const uuid = z.uuid().transform((id) => id.toLowerCase());
const revision = z
  .string()
  .regex(/^[1-9][0-9]{0,15}$/)
  .transform(Number)
  .pipe(z.number().int().positive().max(Number.MAX_SAFE_INTEGER));
const expectedVersion = z
  .number()
  .int()
  .positive()
  .max(Number.MAX_SAFE_INTEGER);

export const refundRequestCommand = z.strictObject({
  amount: money,
  currency,
  reason: z.string().trim().min(3).max(240),
  lines: z
    .strictObject({
      orderLineId: uuid,
      quantity: z.string().regex(/^[0-9]{1,14}(?:\.[0-9]{1,6})?$/),
    })
    .array()
    .max(100)
    .optional(),
});
export const refundDecisionCommand = z.strictObject({
  expectedVersion,
  decision: z.enum(['approve', 'reject']),
  note: z.string().trim().min(1).max(240).optional(),
});
export const refundExecuteCommand = z.strictObject({
  expectedVersion,
  cashSessionId: uuid,
});
export const refundCancelCommand = z.strictObject({ expectedVersion });

const status = z.enum([
  'requested',
  'approved',
  'rejected',
  'cancelled',
  'completed',
  'uncertain',
]);
const lineOut = z.object({
  orderLineId: z.uuid(),
  quantity: z.string(),
  amount: outMoney,
  tax: outMoney,
});
const requested = z.object({
  refundId: z.uuid(),
  paymentId: z.uuid(),
  orderId: z.uuid(),
  status,
  version: revision,
  currency,
  amount: outMoney,
  approvalRequired: z.boolean(),
  refundableRemaining: outMoney,
  lines: lineOut.array(),
});
const decided = z.object({
  refundId: z.uuid(),
  status,
  version: revision,
});
const executed = z.object({
  refundId: z.uuid(),
  paymentId: z.uuid(),
  orderId: z.uuid(),
  status: z.literal('completed'),
  version: revision,
  sessionId: z.uuid(),
  currency,
  amount: outMoney,
  sessionVersion: revision,
});
const detail = z.object({
  refundId: z.uuid(),
  paymentId: z.uuid(),
  orderId: z.uuid(),
  status,
  version: revision,
  currency,
  amount: outMoney,
  autoApproved: z.boolean(),
  sessionId: z.uuid().nullable(),
  lines: lineOut.extend({ disposition: z.string() }).array(),
});
const paymentState = z.object({
  paymentId: z.uuid(),
  currency,
  refundableRemaining: z.string(),
});

export function refundError(error: {
  code: string;
  message: string;
}): ErrorCode {
  switch (error.code) {
    case '42501':
      return 'FORBIDDEN';
    case 'PT404':
      return 'NOT_FOUND';
    case 'PT422':
      return error.message === 'refund_limit_exceeded'
        ? 'REFUND_LIMIT'
        : 'VALIDATION_FAILED';
    case 'PT409':
      switch (error.message) {
        case 'refund_key_conflict':
          return 'IDEMPOTENCY_CONFLICT';
        case 'refund_version_conflict':
          return 'VERSION_CONFLICT';
        default:
          return 'INVALID_STATE';
      }
    default:
      return 'DEPENDENCY_UNAVAILABLE';
  }
}

const unavailable = { error: 'DEPENDENCY_UNAVAILABLE' as const };

export async function requestRefund(
  api: RefundApi,
  scope: Scope,
  paymentId: string,
  operationId: string,
  command: z.infer<typeof refundRequestCommand>,
) {
  const state = await api.rpc('cash_payment_refund_state', {
    ...scope,
    p_payment_id: paymentId,
  });
  if (state.error) return { error: refundError(state.error) };
  const known = paymentState.safeParse(state.data);
  if (!known.success || known.data.paymentId !== paymentId) return unavailable;
  if (known.data.currency !== command.currency)
    return { error: 'VALIDATION_FAILED' as const };
  const { data, error } = await api.rpc('request_cash_refund', {
    ...scope,
    p_payment_id: paymentId,
    p_amount: command.amount,
    p_reason: command.reason,
    p_lines: command.lines ?? [],
    p_operation_id: operationId,
  });
  if (error) return { error: refundError(error) };
  const parsed = requested.safeParse(data);
  if (!parsed.success || parsed.data.paymentId !== paymentId)
    return unavailable;
  return { data: parsed.data };
}

export async function decideRefund(
  api: RefundApi,
  scope: Scope,
  refundId: string,
  operationId: string,
  command: z.infer<typeof refundDecisionCommand>,
) {
  const { data, error } = await api.rpc('decide_cash_refund', {
    ...scope,
    p_refund_id: refundId,
    p_expected_version: command.expectedVersion,
    p_decision: command.decision,
    p_note: command.note ?? null,
    p_operation_id: operationId,
  });
  if (error) return { error: refundError(error) };
  const parsed = decided.safeParse(data);
  if (!parsed.success || parsed.data.refundId !== refundId) return unavailable;
  return { data: parsed.data };
}

export async function cancelRefund(
  api: RefundApi,
  scope: Scope,
  refundId: string,
  operationId: string,
  command: z.infer<typeof refundCancelCommand>,
) {
  const { data, error } = await api.rpc('cancel_cash_refund', {
    ...scope,
    p_refund_id: refundId,
    p_expected_version: command.expectedVersion,
    p_operation_id: operationId,
  });
  if (error) return { error: refundError(error) };
  const parsed = decided.safeParse(data);
  if (!parsed.success || parsed.data.refundId !== refundId) return unavailable;
  return { data: parsed.data };
}

export async function executeRefund(
  api: RefundApi,
  scope: Scope,
  refundId: string,
  operationId: string,
  command: z.infer<typeof refundExecuteCommand>,
) {
  const { data, error } = await api.rpc('execute_cash_refund', {
    ...scope,
    p_refund_id: refundId,
    p_cash_session_id: command.cashSessionId,
    p_expected_version: command.expectedVersion,
    p_operation_id: operationId,
  });
  if (error) return { error: refundError(error) };
  const parsed = executed.safeParse(data);
  if (
    !parsed.success ||
    parsed.data.refundId !== refundId ||
    parsed.data.sessionId !== command.cashSessionId
  )
    return unavailable;
  return { data: parsed.data };
}

export async function readRefund(
  api: RefundApi,
  scope: Scope,
  refundId: string,
) {
  const { data, error } = await api.rpc('cash_refund_detail', {
    ...scope,
    p_refund_id: refundId,
  });
  if (error) return { error: refundError(error) };
  const parsed = detail.safeParse(data);
  if (!parsed.success || parsed.data.refundId !== refundId) return unavailable;
  return { data: parsed.data };
}
