import { expect, test, vi } from 'vitest';
import {
  refundDecisionCommand,
  refundError,
  refundExecuteCommand,
  refundRequestCommand,
  requestRefund,
} from '../../apps/web/src/lib/order-refund';

const id = '11111111-1111-4111-8111-111111111111';
const scope = { p_tenant_id: id, p_branch_id: id };

test('BRD-041 request schema is strict and decimal-exact', () => {
  const ok = { amount: '23.20', currency: 'MXN', reason: 'Producto dañado' };
  expect(refundRequestCommand.safeParse(ok).success).toBe(true);
  for (const bad of [
    { ...ok, amount: '23.205' },
    { ...ok, amount: 23.2 },
    { ...ok, currency: 'EUR' },
    { ...ok, reason: 'no' },
    { ...ok, tenantId: id },
    { ...ok, lines: [{ orderLineId: id, quantity: '1', amount: '1.00' }] },
  ])
    expect(refundRequestCommand.safeParse(bad).success).toBe(false);
});

test('decision and execute commands require version and known values', () => {
  expect(
    refundDecisionCommand.safeParse({ expectedVersion: 1, decision: 'approve' })
      .success,
  ).toBe(true);
  expect(
    refundDecisionCommand.safeParse({ expectedVersion: 0, decision: 'approve' })
      .success,
  ).toBe(false);
  expect(
    refundDecisionCommand.safeParse({ expectedVersion: 1, decision: 'x' })
      .success,
  ).toBe(false);
  expect(
    refundExecuteCommand.safeParse({ expectedVersion: 2, cashSessionId: id })
      .success,
  ).toBe(true);
  expect(refundExecuteCommand.safeParse({ expectedVersion: 2 }).success).toBe(
    false,
  );
});

test('database errors map to canonical codes without leaking messages', () => {
  const map = (code: string, message: string) => refundError({ code, message });
  expect(map('42501', 'refund_self_approval')).toBe('FORBIDDEN');
  expect(map('PT404', 'refund_not_found')).toBe('NOT_FOUND');
  expect(map('PT422', 'refund_limit_exceeded')).toBe('REFUND_LIMIT');
  expect(map('PT422', 'refund_invalid')).toBe('VALIDATION_FAILED');
  expect(map('PT409', 'refund_key_conflict')).toBe('IDEMPOTENCY_CONFLICT');
  expect(map('PT409', 'refund_version_conflict')).toBe('VERSION_CONFLICT');
  expect(map('PT409', 'cash_insufficient_funds')).toBe('INVALID_STATE');
  expect(map('XX000', 'boom')).toBe('DEPENDENCY_UNAVAILABLE');
});

test('a currency different from the payment is rejected before any mutation', async () => {
  const rpc = vi.fn(async (name: string) => ({
    data:
      name === 'cash_payment_refund_state'
        ? { paymentId: id, currency: 'USD', refundableRemaining: '10.00' }
        : null,
    error: null,
  }));
  const result = await requestRefund({ rpc } as never, scope, id, id, {
    amount: '1.00',
    currency: 'MXN',
    reason: 'Motivo válido',
  });
  expect(result.error).toBe('VALIDATION_FAILED');
  expect(rpc).toHaveBeenCalledTimes(1);
});

test('a malformed database answer is never reported as success', async () => {
  const rpc = vi.fn(async (name: string) => ({
    data:
      name === 'cash_payment_refund_state'
        ? { paymentId: id, currency: 'MXN', refundableRemaining: '10.00' }
        : { refundId: id, status: 'completed' },
    error: null,
  }));
  const result = await requestRefund({ rpc } as never, scope, id, id, {
    amount: '1.00',
    currency: 'MXN',
    reason: 'Motivo válido',
  });
  expect(result.error).toBe('DEPENDENCY_UNAVAILABLE');
});
