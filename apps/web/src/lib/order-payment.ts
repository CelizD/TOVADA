import type { ErrorCode } from '@tavora/contracts';
import { z } from 'zod';
import type { activeAuth } from './auth';
import { orderVersion } from './order-confirmation';

type OrdersApi = ReturnType<
  NonNullable<Awaited<ReturnType<typeof activeAuth>>>['client']['schema']
>;

const money = z.string().regex(/^[0-9]{1,14}(?:\.[0-9]{1,2})?$/);
const receiptMoney = z.string().regex(/^[0-9]{1,14}\.[0-9]{2}$/);
const uuid = z.uuid().transform((id) => id.toLowerCase());
export const cashPaymentCommand = z.strictObject({
  method: z.literal('cash'),
  amount: money,
  received: money,
  currency: z.enum(['MXN', 'USD']),
  expectedVersion: z.number().int().positive(),
  cashSessionId: uuid,
});

const receipt = z.object({
  paymentId: z.uuid(),
  orderId: z.uuid(),
  sessionId: z.uuid(),
  currency: z.enum(['MXN', 'USD']),
  received: receiptMoney,
  applied: receiptMoney,
  change: receiptMoney,
  remaining: receiptMoney,
  version: orderVersion,
});

function paymentError(error: { code: string; message: string }): ErrorCode {
  switch (error.code) {
    case '42501':
      return 'FORBIDDEN';
    case 'PT404':
      return 'NOT_FOUND';
    case 'PT422':
      return 'VALIDATION_FAILED';
    case 'PT409':
      switch (error.message) {
        case 'cash_payment_key_conflict':
          return 'IDEMPOTENCY_CONFLICT';
        case 'cash_payment_version_conflict':
          return 'VERSION_CONFLICT';
        default:
          return 'INVALID_STATE';
      }
    default:
      return 'DEPENDENCY_UNAVAILABLE';
  }
}

export async function captureCashPayment(
  api: OrdersApi,
  scope: { p_tenant_id: string; p_branch_id: string },
  orderId: string,
  operationId: string,
  command: z.infer<typeof cashPaymentCommand>,
) {
  const { data, error } = await api.rpc('capture_versioned_cash_payment', {
    ...scope,
    p_order_id: orderId,
    p_cash_session_id: command.cashSessionId,
    p_currency: command.currency,
    p_received: command.received,
    p_applied: command.amount,
    p_operation_id: operationId,
    p_expected_version: command.expectedVersion,
  });
  if (error) return { error: paymentError(error) };
  const parsed = receipt.safeParse(data);
  if (
    !parsed.success ||
    parsed.data.orderId !== orderId ||
    parsed.data.sessionId !== command.cashSessionId ||
    parsed.data.currency !== command.currency
  )
    return { error: 'DEPENDENCY_UNAVAILABLE' as const };
  const { version, ...result } = parsed.data;
  return {
    data: {
      ...result,
      status: 'captured' as const,
      version: 1,
      cashSessionVersion: version,
    },
  };
}
