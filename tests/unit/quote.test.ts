import { expect, test } from 'vitest';
import {
  quoteCart,
  type QuoteLineInput,
} from '../../packages/domain/src/index';

const first = '00000000-0000-4000-8000-000000000001';
const second = '00000000-0000-4000-8000-000000000002';

function line(
  id: string,
  changes: Partial<QuoteLineInput> = {},
): QuoteLineInput {
  return {
    id,
    currency: 'MXN',
    quantity: '1',
    unitPrice: '1.00',
    unitModifierAmounts: [],
    lineDiscount: '0.00',
    tax: { rate: '0', inclusive: false },
    ...changes,
  };
}

test('reconciles the approved inclusive-tax example with a line discount', () => {
  const result = quoteCart('MXN', [
    line(first, {
      quantity: '2',
      unitPrice: '58.00',
      lineDiscount: '11.60',
      tax: { rate: '0.16', inclusive: true },
    }),
  ]);
  expect(result).toMatchObject({
    subtotal: '90.00',
    tax: '14.40',
    total: '104.40',
  });
});

test('includes modifier price in a fractional quantity and computes excluded tax', () => {
  const result = quoteCart('MXN', [
    line(first, {
      quantity: '0.375000',
      unitPrice: '12.50',
      unitModifierAmounts: ['0.50'],
      tax: { rate: '0.16', inclusive: false },
    }),
  ]);
  expect(result).toMatchObject({
    subtotal: '4.88',
    tax: '0.78',
    total: '5.66',
  });
});

test('allocates the order-discount cent by ascending UUID on a tie', () => {
  const result = quoteCart('MXN', [line(second), line(first)], '0.01');
  expect(result.total).toBe('1.99');
  expect(result.lines.map((item) => item.orderDiscount)).toEqual([
    '0.00',
    '0.01',
  ]);
});

test('AT-X18 allocates a two-cent discount across three lines without losing cents', () => {
  const third = '00000000-0000-4000-8000-000000000003';
  const result = quoteCart(
    'MXN',
    [line(third), line(first), line(second)],
    '0.02',
  );
  expect(result.total).toBe('2.98');
  expect(result.lines.map((item) => [item.orderDiscount, item.total])).toEqual([
    ['0.00', '1.00'],
    ['0.01', '0.99'],
    ['0.01', '0.99'],
  ]);
});

test('allocates display rounding once across the document', () => {
  const result = quoteCart('MXN', [
    line(second, { quantity: '0.5', unitPrice: '0.01' }),
    line(first, { quantity: '0.5', unitPrice: '0.01' }),
  ]);
  expect(result.total).toBe('0.01');
  expect(result.lines.map((item) => item.total)).toEqual(['0.00', '0.01']);
});

test('preserves document cents when tax changes the rounding residual', () => {
  const result = quoteCart('MXN', [
    line(first, {
      quantity: '0.45',
      unitPrice: '0.10',
      tax: { rate: '0.16', inclusive: false },
    }),
  ]);
  expect(result).toMatchObject({
    subtotal: '0.05',
    tax: '0.00',
    total: '0.05',
  });
});

test('rejects mixed currencies, malformed quantities, duplicate IDs and over-discounting', () => {
  expect(() => quoteCart('MXN', [line(first, { currency: 'USD' })])).toThrow();
  expect(() => quoteCart('MXN', [line(first, { quantity: '1e-3' })])).toThrow();
  expect(() => quoteCart('MXN', [line(first), line(first)])).toThrow();
  expect(() => quoteCart('MXN', [line(first)], '1.01')).toThrow();
  expect(() =>
    quoteCart('MXN', [line(first, { unitPrice: '0.001' })], '0.01'),
  ).toThrow();
});

test('accepts an empty cart and rejects output above the currency range', () => {
  expect(quoteCart('USD', [])).toEqual({
    currency: 'USD',
    subtotal: '0.00',
    tax: '0.00',
    total: '0.00',
    lines: [],
  });
  expect(() =>
    quoteCart('MXN', [
      line(first, { unitPrice: '99999999999999.99', quantity: '2' }),
    ]),
  ).toThrow();
});
