import type { ErrorCode } from '@tavora/contracts';
import { z } from 'zod';
import type { activeAuth } from './auth';

type OrdersApi = ReturnType<
  NonNullable<Awaited<ReturnType<typeof activeAuth>>>['client']['schema']
>;

export const confirmationCommand = z.strictObject({
  expectedVersion: z.number().int().positive(),
});

export const orderVersion = z
  .string()
  .regex(/^[1-9][0-9]*$/)
  .transform(Number)
  .pipe(z.number().int().positive());

const receipt = z.object({
  orderId: z.uuid(),
  status: z.literal('confirmed'),
  version: orderVersion,
});

function confirmationError(error: {
  code: string;
  message: string;
}): ErrorCode {
  switch (error.code) {
    case '42501':
      return 'FORBIDDEN';
    case 'PT404':
      return 'NOT_FOUND';
    case 'PT422':
      return 'VALIDATION_FAILED';
    case 'PT409':
      switch (error.message) {
        case 'order_confirm_key_conflict':
          return 'IDEMPOTENCY_CONFLICT';
        case 'order_confirm_version_conflict':
          return 'VERSION_CONFLICT';
        case 'order_confirm_offer_changed':
          return 'PRICE_CHANGED';
        case 'order_confirm_stock_source_required':
        case 'order_confirm_insufficient_stock':
          return 'STOCK_CONFLICT';
        default:
          return 'INVALID_STATE';
      }
    default:
      return 'DEPENDENCY_UNAVAILABLE';
  }
}

export async function confirmSavedOrder(
  api: OrdersApi,
  scope: { p_tenant_id: string; p_branch_id: string },
  orderId: string,
  expectedVersion: number,
  operationId: string,
) {
  const { data, error } = await api.rpc('confirm_pos_order', {
    ...scope,
    p_order_id: orderId,
    p_expected_version: expectedVersion,
    p_operation_id: operationId,
  });
  if (error) return { error: confirmationError(error) };
  const parsed = receipt.safeParse(data);
  return parsed.success && parsed.data.orderId === orderId
    ? { data: parsed.data }
    : { error: 'DEPENDENCY_UNAVAILABLE' as const };
}
