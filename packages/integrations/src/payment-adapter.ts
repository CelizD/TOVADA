// Provider-independent contract. No live adapter is registered by this package.
export type PaymentIntent = Readonly<{
  operationId: string;
  currency: 'MXN' | 'USD';
  amountMinor: bigint;
}>;

export type PaymentObservation =
  | Readonly<{ status: 'pending' | 'uncertain' }>
  | Readonly<{
      status: 'authorized' | 'captured' | 'failed';
      providerReference: string;
    }>;

export interface PaymentAdapter {
  // The same operationId must be passed as the provider idempotency key.
  createIntent(intent: PaymentIntent): Promise<PaymentObservation>;
  capture(intent: PaymentIntent): Promise<PaymentObservation>;
  // Query by stable operation ID even when the capture response was lost.
  lookup(operationId: string): Promise<PaymentObservation>;
}

export async function observeUncertainPayment(
  adapter: PaymentAdapter,
  operationId: string,
): Promise<PaymentObservation> {
  // An uncertain result must never trigger another capture here.
  return adapter.lookup(operationId);
}
