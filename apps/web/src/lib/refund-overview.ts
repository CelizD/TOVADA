import { z } from 'zod';

const money = z.string().regex(/^[0-9]{1,14}\.[0-9]{2}$/);
const currency = z.enum(['MXN', 'USD']);
const revision = z
  .string()
  .regex(/^[1-9][0-9]{0,15}$/)
  .transform(Number)
  .pipe(z.number().int().positive().max(Number.MAX_SAFE_INTEGER));

export const refundStatus = z.enum([
  'requested',
  'approved',
  'rejected',
  'cancelled',
  'completed',
  'uncertain',
]);
export type RefundStatus = z.infer<typeof refundStatus>;

export const refundOverview = z.object({
  orderId: z.uuid(),
  payments: z
    .object({
      paymentId: z.uuid(),
      currency,
      captured: money,
      refunded: money,
      reserved: money,
      refundableRemaining: money,
    })
    .array(),
  refunds: z
    .object({
      refundId: z.uuid(),
      paymentId: z.uuid(),
      status: refundStatus,
      version: revision,
      currency,
      amount: money,
      autoApproved: z.boolean(),
      requestedByMe: z.boolean(),
    })
    .array(),
  sessions: z
    .object({ id: z.uuid(), code: z.string().min(1), currency })
    .array(),
});
export type RefundOverview = z.infer<typeof refundOverview>;

export const statusLabels: Record<RefundStatus, string> = {
  requested: 'Pendiente de aprobación',
  approved: 'Aprobada, pendiente de entrega',
  rejected: 'Rechazada',
  cancelled: 'Cancelada',
  completed: 'Entregada',
  uncertain: 'Resultado por confirmar',
};

/** Safe, localized wording for canonical API errors; never echoes server text. */
export function refundMessage(code: unknown): string {
  switch (code) {
    case 'REFUND_LIMIT':
      return 'El importe supera el saldo reembolsable confirmado por el servidor.';
    case 'VERSION_CONFLICT':
      return 'La devolución cambió. Actualiza el estado e inténtalo de nuevo.';
    case 'IDEMPOTENCY_CONFLICT':
      return 'Esta operación ya se registró con datos distintos. Actualiza el estado.';
    case 'INVALID_STATE':
      return 'La devolución no está en un estado que permita esta acción o la caja no tiene efectivo suficiente.';
    case 'FORBIDDEN':
      return 'No tienes permiso o falta verificar tu segundo factor.';
    case 'NOT_FOUND':
      return 'La devolución o el pago ya no están disponibles en esta sucursal.';
    case 'VALIDATION_FAILED':
      return 'Revisa el importe, el motivo y la caja seleccionada.';
    default:
      return 'No se pudo completar la operación. Inténtalo de nuevo.';
  }
}

const returnPath =
  /^\/pos\?pedido=[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;

/** Accepts only the POS order page, so step-up cannot become an open redirect. */
export function safeReturnPath(value: unknown): string | null {
  return typeof value === 'string' && returnPath.test(value) ? value : null;
}

/**
 * Mirrors sales.cancel_cash_refund: the requester (with refunds.request) or anyone holding
 * refunds.approve may cancel, so a reservation is never stuck when the requester is gone.
 * The server remains the authority; this only decides whether to offer the button.
 */
export function canCancelRefund(
  requestedByMe: boolean,
  can: { request: boolean; approve: boolean },
): boolean {
  return (requestedByMe && can.request) || can.approve;
}
