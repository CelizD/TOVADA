import { expect, test } from 'vitest';
import {
  quoteForeignCash,
  type CashFxQuoteInput,
} from '../../packages/domain/src/cash-fx';

const input: CashFxQuoteInput = {
  baseCurrency: 'MXN',
  tenderCurrency: 'USD',
  outstanding: '300.00',
  tendered: '10.00',
  change: '0.00',
  rate: '18',
};

test('FE-051: USD 10 applies MXN 180 and leaves MXN 120', () => {
  expect(quoteForeignCash(input)).toEqual({
    baseCurrency: 'MXN',
    tenderCurrency: 'USD',
    rate: '18',
    tendered: '10.00',
    change: '0.00',
    net: '10.00',
    applied: '180.00',
    remaining: '120.00',
  });
});

test('change belongs to tender currency and the net is converted once', () => {
  expect(
    quoteForeignCash({ ...input, tendered: '12.00', change: '2.00' }),
  ).toMatchObject({ net: '10.00', applied: '180.00', remaining: '120.00' });
});

test('rounds half-up at the order minor unit boundary', () => {
  expect(
    quoteForeignCash({ ...input, tendered: '0.01', rate: '18.5' }),
  ).toMatchObject({ applied: '0.19', remaining: '299.81' });
  expect(
    quoteForeignCash({ ...input, tendered: '0.01', rate: '18.4999999999' }),
  ).toMatchObject({ applied: '0.18' });
});

test('supports a directed inverse pair without guessing the inverse rate', () => {
  expect(
    quoteForeignCash({
      ...input,
      baseCurrency: 'USD',
      tenderCurrency: 'MXN',
      tendered: '180.00',
      rate: '0.0555555556',
    }),
  ).toMatchObject({ applied: '10.00' });
});

test('rejects invalid rate, change, overpayment and rounded zero', () => {
  for (const rate of ['0', '-1', '1e2', '18.12345678901']) {
    expect(() => quoteForeignCash({ ...input, rate })).toThrow();
  }
  expect(() => quoteForeignCash({ ...input, change: '10.00' })).toThrow();
  expect(() => quoteForeignCash({ ...input, change: '-0.01' })).toThrow();
  expect(() => quoteForeignCash({ ...input, outstanding: '179.99' })).toThrow();
  expect(() =>
    quoteForeignCash({ ...input, tendered: '0.01', rate: '0.01' }),
  ).toThrow();
  expect(() =>
    quoteForeignCash({ ...input, tenderCurrency: 'MXN' }),
  ).toThrow();
});
