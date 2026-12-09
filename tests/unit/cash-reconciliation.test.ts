import { expect, test, vi } from 'vitest';
import {
  cashFinanceError,
  closePolicyCommand,
  readCashReconciliation,
  readCloseReasonPolicies,
  setCloseReasonPolicy,
} from '../../apps/web/src/lib/cash-reconciliation';

const id = '11111111-1111-4111-8111-111111111111';
const scope = { p_tenant_id: id, p_branch_id: id };
const api = (value: unknown) =>
  ({ rpc: vi.fn().mockResolvedValue(value) }) as never;

test('close policy command is strict and decimal-exact', () => {
  const ok = { currency: 'MXN', reasonRequiredAbove: '7.00' };
  expect(closePolicyCommand.safeParse(ok).success).toBe(true);
  for (const bad of [
    { ...ok, currency: 'EUR' },
    { ...ok, reasonRequiredAbove: '-1' },
    { ...ok, reasonRequiredAbove: '1.001' },
    { ...ok, reasonRequiredAbove: 7 },
    { ...ok, extra: 1 },
  ])
    expect(closePolicyCommand.safeParse(bad).success).toBe(false);
});

test('errors map to canonical codes', () => {
  expect(cashFinanceError({ code: '42501', message: '' })).toBe('FORBIDDEN');
  expect(cashFinanceError({ code: 'PT422', message: '' })).toBe(
    'VALIDATION_FAILED',
  );
  expect(cashFinanceError({ code: 'PT409', message: '' })).toBe(
    'INVALID_STATE',
  );
  expect(cashFinanceError({ code: 'X', message: '' })).toBe(
    'DEPENDENCY_UNAVAILABLE',
  );
});

test('database output is validated', async () => {
  const stored = {
    policyId: id,
    currency: 'MXN',
    reasonRequiredAbove: '7.00',
    effectiveFrom: '2026-12-09T10:00:00.000Z',
  };
  const cmd = { currency: 'MXN' as const, reasonRequiredAbove: '7.00' };
  expect(
    (await setCloseReasonPolicy(api({ data: stored, error: null }), scope, cmd))
      .data,
  ).toEqual(stored);
  expect(
    (
      await setCloseReasonPolicy(
        api({ data: { ...stored, currency: 'USD' }, error: null }),
        scope,
        cmd,
      )
    ).error,
  ).toBe('DEPENDENCY_UNAVAILABLE');
  expect(
    (
      await setCloseReasonPolicy(
        api({ data: null, error: { code: '42501', message: '' } }),
        scope,
        cmd,
      )
    ).error,
  ).toBe('FORBIDDEN');
  expect(
    (
      await readCloseReasonPolicies(
        api({ data: [{ ...stored, reasonRequiredAbove: '7' }], error: null }),
        scope,
      )
    ).error,
  ).toBe('DEPENDENCY_UNAVAILABLE');
  const row = {
    sessionId: id,
    businessDate: '2026-12-09',
    status: 'closed',
    currency: 'MXN',
    subledger: '0.00',
    ledger: '0.00',
    difference: '0.00',
    reconciled: true,
  };
  expect(
    (await readCashReconciliation(api({ data: [row], error: null }), scope))
      .data,
  ).toEqual([row]);
  expect(
    (
      await readCashReconciliation(
        api({ data: [{ ...row, ledger: 0 }], error: null }),
        scope,
      )
    ).error,
  ).toBe('DEPENDENCY_UNAVAILABLE');
});
