import { expect, test } from 'vitest';
import { quoteCashPayment } from '../../packages/domain/src/cash-payment';
import {
  observeUncertainPayment,
  type PaymentAdapter,
} from '../../packages/integrations/src/payment-adapter';

test('BRD-037 separates tender, applied amount and change exactly', () => {
  expect(quoteCashPayment('MXN', '85.00', '85.00', '100.00')).toEqual({
    currency: 'MXN',
    applied: '85.00',
    received: '100.00',
    change: '15.00',
    remaining: '0.00',
  });
});

test('partial payments preserve the outstanding amount', () => {
  expect(quoteCashPayment('USD', '85.00', '50.01', '50.02')).toMatchObject({
    change: '0.01',
    remaining: '34.99',
  });
});

test('rejects invalid tender, overapplication, zero and fractional cents', () => {
  expect(() => quoteCashPayment('MXN', '85.00', '86.00', '100.00')).toThrow();
  expect(() => quoteCashPayment('MXN', '85.00', '85.00', '84.99')).toThrow();
  expect(() => quoteCashPayment('MXN', '85.00', '0.00', '100.00')).toThrow();
  expect(() => quoteCashPayment('MXN', '85.00', '1.001', '100.00')).toThrow();
});

test('an uncertain capture only queries the original operation', async () => {
  const adapter: PaymentAdapter = {
    createIntent: async () => {
      throw new Error('unexpected intent');
    },
    capture: async () => {
      throw new Error('unexpected capture');
    },
    lookup: async (operationId) => {
      expect(operationId).toBe('original-operation');
      return { status: 'captured', providerReference: 'synthetic-reference' };
    },
  };
  await expect(
    observeUncertainPayment(adapter, 'original-operation'),
  ).resolves.toEqual({
    status: 'captured',
    providerReference: 'synthetic-reference',
  });
});
