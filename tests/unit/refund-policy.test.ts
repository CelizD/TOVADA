import { expect, test, vi } from 'vitest';
import {
  expireStaleRefunds,
  readRefundPolicies,
  refundPolicyCommand,
  refundPolicyError,
  setRefundPolicy,
} from '../../apps/web/src/lib/refund-policy';

const id = '11111111-1111-4111-8111-111111111111';
const scope = { p_tenant_id: id, p_branch_id: id };
const ok = { currency: 'MXN', autoApproveUpTo: '50.00', expiresAfterHours: 24 };

test('policy command is strict and decimal-exact', () => {
  expect(refundPolicyCommand.safeParse(ok).success).toBe(true);
  expect(
    refundPolicyCommand.safeParse({ ...ok, expiresAfterHours: null }).success,
  ).toBe(true);
  for (const bad of [
    { ...ok, currency: 'EUR' },
    { ...ok, autoApproveUpTo: '-1' },
    { ...ok, autoApproveUpTo: '50.001' },
    { ...ok, autoApproveUpTo: 50 },
    { ...ok, expiresAfterHours: 0 },
    { ...ok, expiresAfterHours: 721 },
    { ...ok, extra: true },
  ])
    expect(refundPolicyCommand.safeParse(bad).success).toBe(false);
});

test('database errors map to canonical codes', () => {
  expect(refundPolicyError({ code: '42501', message: 'x' })).toBe('FORBIDDEN');
  expect(refundPolicyError({ code: 'PT422', message: 'x' })).toBe(
    'VALIDATION_FAILED',
  );
  expect(refundPolicyError({ code: 'PT409', message: 'x' })).toBe(
    'INVALID_STATE',
  );
  expect(refundPolicyError({ code: 'XX000', message: 'x' })).toBe(
    'DEPENDENCY_UNAVAILABLE',
  );
});

const stored = {
  policyId: id,
  currency: 'MXN',
  autoApproveUpTo: '50.00',
  expiresAfterHours: 24,
  effectiveFrom: '2026-12-09T10:00:00.000Z',
};

test('set, read and expire validate what the database returns', async () => {
  const rpc = vi.fn();
  const api = { rpc } as never;
  rpc.mockResolvedValueOnce({ data: stored, error: null });
  expect((await setRefundPolicy(api, scope, ok)).data).toEqual(stored);
  expect(rpc).toHaveBeenCalledWith('set_refund_policy', {
    ...scope,
    p_currency: 'MXN',
    p_auto_approve_up_to: '50.00',
    p_expires_after_hours: 24,
  });
  rpc.mockResolvedValueOnce({
    data: { ...stored, currency: 'USD' },
    error: null,
  });
  expect((await setRefundPolicy(api, scope, ok)).error).toBe(
    'DEPENDENCY_UNAVAILABLE',
  );
  rpc.mockResolvedValueOnce({
    data: null,
    error: { code: '42501', message: 'x' },
  });
  expect((await setRefundPolicy(api, scope, ok)).error).toBe('FORBIDDEN');
  const row = {
    currency: stored.currency,
    autoApproveUpTo: stored.autoApproveUpTo,
    expiresAfterHours: stored.expiresAfterHours,
    effectiveFrom: stored.effectiveFrom,
  };
  rpc.mockResolvedValueOnce({ data: [row], error: null });
  expect((await readRefundPolicies(api, scope)).data).toEqual([row]);
  rpc.mockResolvedValueOnce({
    data: [{ ...row, autoApproveUpTo: '5' }],
    error: null,
  });
  expect((await readRefundPolicies(api, scope)).error).toBe(
    'DEPENDENCY_UNAVAILABLE',
  );
  rpc.mockResolvedValueOnce({ data: 2, error: null });
  expect((await expireStaleRefunds(api, scope)).data).toBe(2);
  rpc.mockResolvedValueOnce({ data: -1, error: null });
  expect((await expireStaleRefunds(api, scope)).error).toBe(
    'DEPENDENCY_UNAVAILABLE',
  );
});
