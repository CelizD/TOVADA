import { expect, test } from 'vitest';
import {
  reconcileUncertainRefund,
  resolveRefundObservation,
  submitRefund,
  type RefundAdapter,
  type RefundIntent,
  type RefundObservation,
} from '../../packages/integrations/src/refund-adapter';

const intent: RefundIntent = {
  operationId: 'refund-operation-1',
  currency: 'MXN',
  amountMinor: 2320n,
};

function double(
  refund: () => Promise<RefundObservation>,
  lookups: (() => Promise<RefundObservation>)[],
) {
  const calls = { refund: 0, lookup: 0, ids: [] as string[] };
  const adapter: RefundAdapter = {
    refund: async () => {
      calls.refund += 1;
      return refund();
    },
    lookupRefund: async (operationId) => {
      calls.ids.push(operationId);
      const next = lookups[Math.min(calls.lookup, lookups.length - 1)];
      calls.lookup += 1;
      if (!next) throw new Error('no lookup scripted');
      return next();
    },
  };
  return { adapter, calls };
}

test('BRD-038 a refund timeout is uncertain and is resolved by querying the original operation', async () => {
  const { adapter, calls } = double(async () => {
    throw new Error('timeout');
  }, [
    async () => ({ status: 'pending' }),
    async () => ({ status: 'refunded', providerReference: 'synthetic-ref' }),
  ]);
  const sent = await submitRefund(adapter, intent);
  expect(sent).toEqual({ status: 'uncertain' });
  const result = await reconcileUncertainRefund(adapter, intent.operationId);
  expect(result).toEqual({
    resolution: 'completed',
    lookups: 2,
    providerReference: 'synthetic-ref',
  });
  expect(calls.refund).toBe(1);
  expect(calls.ids).toEqual([intent.operationId, intent.operationId]);
});

test('a definitive provider failure resolves as failed without resending', async () => {
  const { adapter, calls } = double(
    async () => ({ status: 'uncertain' }),
    [async () => ({ status: 'failed' })],
  );
  await submitRefund(adapter, intent);
  await expect(
    reconcileUncertainRefund(adapter, intent.operationId),
  ).resolves.toEqual({ resolution: 'failed', lookups: 1 });
  expect(calls.refund).toBe(1);
});

test('lookups are bounded and an unresolved refund stays uncertain', async () => {
  const { adapter, calls } = double(
    async () => ({ status: 'pending' }),
    [
      async () => {
        throw new Error('provider unavailable');
      },
    ],
  );
  const result = await reconcileUncertainRefund(adapter, 'op', 4);
  expect(result).toEqual({ resolution: 'still_uncertain', lookups: 4 });
  expect(calls.lookup).toBe(4);
  expect(calls.refund).toBe(0);
  const capped = await reconcileUncertainRefund(adapter, 'op', 1000);
  expect(capped.lookups).toBe(10);
});

test('success without provider evidence is never accepted', async () => {
  expect(
    resolveRefundObservation({ status: 'refunded', providerReference: ' ' }),
  ).toBe('still_uncertain');
  const { adapter } = double(
    async () => ({ status: 'uncertain' }),
    [async () => ({ status: 'refunded', providerReference: '' })],
  );
  const result = await reconcileUncertainRefund(adapter, 'op', 2);
  expect(result.resolution).toBe('still_uncertain');
});

test('invalid intents and requests are rejected before any provider call', async () => {
  const { adapter, calls } = double(
    async () => ({ status: 'uncertain' }),
    [async () => ({ status: 'pending' })],
  );
  await expect(
    submitRefund(adapter, { ...intent, amountMinor: 0n }),
  ).rejects.toThrow(RangeError);
  await expect(
    submitRefund(adapter, { ...intent, operationId: ' ' }),
  ).rejects.toThrow(RangeError);
  await expect(reconcileUncertainRefund(adapter, '')).rejects.toThrow(
    RangeError,
  );
  await expect(reconcileUncertainRefund(adapter, 'op', 0)).rejects.toThrow(
    RangeError,
  );
  expect(calls.refund + calls.lookup).toBe(0);
});

// Deterministic randomized invariants (seeded; fast-check is not installed).
test('invariants hold over seeded random provider behaviour', async () => {
  let seed = 20261209;
  const next = (n: number) => {
    seed = (seed * 1664525 + 1013904223) % 4294967296;
    return seed % n;
  };
  const kinds = [
    'pending',
    'uncertain',
    'refunded',
    'failed',
    'throw',
  ] as const;
  for (let run = 0; run < 300; run += 1) {
    const script = Array.from({ length: 1 + next(6) }, () => kinds[next(5)]);
    const sawEvidence = new Set<string>();
    const lookups = script.map(
      (kind) => async (): Promise<RefundObservation> => {
        if (kind === 'throw') throw new Error('network');
        if (kind === 'refunded') {
          sawEvidence.add('ref');
          return { status: 'refunded', providerReference: 'ref-' + run };
        }
        if (kind === 'failed') return { status: 'failed' };
        return { status: kind };
      },
    );
    const { adapter, calls } = double(
      async () => ({ status: 'uncertain' }),
      lookups,
    );
    await submitRefund(adapter, intent);
    const result = await reconcileUncertainRefund(
      adapter,
      intent.operationId,
      1 + next(8),
    );
    expect(calls.refund).toBe(1);
    expect(calls.lookup).toBe(result.lookups);
    expect(calls.ids.every((id) => id === intent.operationId)).toBe(true);
    if (result.resolution === 'completed') {
      expect(sawEvidence.has('ref')).toBe(true);
      expect(result.providerReference).toBe('ref-' + run);
    }
    if (result.resolution !== 'still_uncertain')
      expect(result.lookups).toBeLessThanOrEqual(10);
  }
});
