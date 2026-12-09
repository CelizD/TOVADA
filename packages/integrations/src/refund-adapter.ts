// Provider-independent refund contract (RD-07.03, cut 4). No live adapter is registered: the
// provider is pending ADR-011. Cash refunds never use this path; it frames the uncertain-state
// rule for future provider refunds (API §05, BRD-038): query the original operation, never refund twice.
export type RefundIntent = Readonly<{
  operationId: string;
  currency: 'MXN' | 'USD';
  amountMinor: bigint;
}>;

export type RefundObservation =
  | Readonly<{ status: 'pending' | 'uncertain' }>
  | Readonly<{ status: 'refunded'; providerReference: string }>
  | Readonly<{ status: 'failed' }>;

export interface RefundAdapter {
  // The same operationId must be passed as the provider idempotency key.
  refund(intent: RefundIntent): Promise<RefundObservation>;
  // Query by stable operation ID even when the refund response was lost.
  lookupRefund(operationId: string): Promise<RefundObservation>;
}

export type RefundResolution = 'completed' | 'failed' | 'still_uncertain';

export type RefundReconciliation = Readonly<{
  resolution: RefundResolution;
  lookups: number;
  providerReference?: string;
}>;

const maxLookupsLimit = 10;

/** Maps one provider observation to a resolution. Success requires provider evidence. */
export function resolveRefundObservation(
  observation: RefundObservation,
): RefundResolution {
  switch (observation.status) {
    case 'refunded':
      return typeof observation.providerReference === 'string' &&
        observation.providerReference.trim() !== ''
        ? 'completed'
        : 'still_uncertain';
    case 'failed':
      return 'failed';
    default:
      return 'still_uncertain';
  }
}

/** Sends the refund once. A thrown error or timeout is uncertain, never a reason to resend. */
export async function submitRefund(
  adapter: Pick<RefundAdapter, 'refund'>,
  intent: RefundIntent,
): Promise<RefundObservation> {
  if (
    intent.operationId.trim() === '' ||
    intent.amountMinor <= 0n ||
    !['MXN', 'USD'].includes(intent.currency)
  )
    throw new RangeError('Invalid refund intent');
  try {
    return await adapter.refund(intent);
  } catch {
    return { status: 'uncertain' };
  }
}

/**
 * Resolves an uncertain refund by querying the original operation only; the adapter type exposes
 * no way to refund again. Lookups are bounded: waiting between them belongs to the worker.
 */
export async function reconcileUncertainRefund(
  adapter: Pick<RefundAdapter, 'lookupRefund'>,
  operationId: string,
  maxLookups = 3,
): Promise<RefundReconciliation> {
  if (
    operationId.trim() === '' ||
    !Number.isInteger(maxLookups) ||
    maxLookups < 1
  )
    throw new RangeError('Invalid reconciliation request');
  const limit = Math.min(maxLookups, maxLookupsLimit);
  let lookups = 0;
  while (lookups < limit) {
    lookups += 1;
    let observation: RefundObservation;
    try {
      observation = await adapter.lookupRefund(operationId);
    } catch {
      continue;
    }
    const resolution = resolveRefundObservation(observation);
    if (resolution === 'completed' && observation.status === 'refunded')
      return {
        resolution,
        lookups,
        providerReference: observation.providerReference,
      };
    if (resolution === 'failed') return { resolution, lookups };
  }
  return { resolution: 'still_uncertain', lookups };
}
