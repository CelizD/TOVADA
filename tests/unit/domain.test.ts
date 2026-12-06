import { test, expect } from 'vitest';
import {
  parseMoney,
  addMoney,
  formatMoney,
} from '../../packages/domain/src/index';
import { isUuid, isExpectedVersion } from '../../packages/contracts/src/index';
test('exact addition', () =>
  expect(
    formatMoney(addMoney(parseMoney('MXN', '0.10'), parseMoney('MXN', '0.20'))),
  ).toBe('0.30'));
test('currency mismatch', () =>
  expect(() =>
    addMoney(parseMoney('MXN', '1.00'), parseMoney('USD', '1.00')),
  ).toThrow());
test('reject malformed amounts', () => {
  for (const v of ['1e2', '1.001', 'NaN', '01.00'])
    expect(() => parseMoney('MXN', v)).toThrow();
});
test('contract validation', () => {
  expect(isUuid('bad')).toBe(false);
  expect(isExpectedVersion(-1)).toBe(false);
  expect(isExpectedVersion(0)).toBe(true);
});
