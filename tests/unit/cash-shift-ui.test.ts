import { expect, test } from 'vitest';
import {
  normalizeAmount,
  previewDifference,
  shiftMessage,
} from '../../apps/web/src/lib/cash-shift-ui';

test('typed amounts normalize to exact two decimals or are rejected', () => {
  expect(normalizeAmount('1240')).toBe('1240.00');
  expect(normalizeAmount(' 1240.5 ')).toBe('1240.50');
  expect(normalizeAmount('0.07')).toBe('0.07');
  for (const bad of ['', '-1', '1,5', '1.234', 'abc', '1e3', '.5'])
    expect(normalizeAmount(bad)).toBeNull();
});

test('E2E-04 preview: counted 1240 against available 1250 is -10.00', () => {
  expect(previewDifference('MXN', '1240', '1250.00')).toEqual({
    minor: -1000n,
    text: '-10.00',
  });
  expect(previewDifference('USD', '25', '25.50')?.text).toBe('-0.50');
  expect(previewDifference('MXN', '1250.00', '1250.00')).toEqual({
    minor: 0n,
    text: '0.00',
  });
  expect(previewDifference('MXN', '1260.5', '1250.00')?.text).toBe('10.50');
  expect(previewDifference('MXN', 'x', '1250.00')).toBeNull();
});

test('messages are Spanish, specific and never echo server text', () => {
  expect(shiftMessage('VERSION_CONFLICT')).toMatch(/cuenta de nuevo/);
  expect(shiftMessage('VALIDATION_FAILED')).toMatch(/motivo/);
  expect(shiftMessage('whatever')).toMatch(/Inténtalo de nuevo/);
});
