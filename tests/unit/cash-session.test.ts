import { expect, test, vi } from 'vitest';
import {
  cashCloseCommand,
  cashOpenCommand,
  cashSessionError,
  closeCashSession,
  openCashSession,
  readCashSession,
  readShiftOverview,
} from '../../apps/web/src/lib/cash-session';

const id = '11111111-1111-4111-8111-111111111111';
const scope = { p_tenant_id: id, p_branch_id: id };

test('open command is strict, decimal-exact and needs one currency', () => {
  const ok = { registerId: id, openingAmounts: { MXN: '500.00' } };
  expect(cashOpenCommand.safeParse(ok).success).toBe(true);
  expect(
    cashOpenCommand.safeParse({
      registerId: id,
      openingAmounts: { MXN: '500', USD: '20.5' },
    }).success,
  ).toBe(true);
  for (const bad of [
    { ...ok, openingAmounts: {} },
    { ...ok, openingAmounts: { MXN: '500.005' } },
    { ...ok, openingAmounts: { MXN: 500 } },
    { ...ok, openingAmounts: { EUR: '1.00' } },
    { ...ok, tenantId: id },
    { openingAmounts: ok.openingAmounts },
  ])
    expect(cashOpenCommand.safeParse(bad).success).toBe(false);
});

test('close command needs a version and distinct counted currencies', () => {
  const ok = {
    expectedVersion: 3,
    counts: [{ currency: 'MXN', counted: '1240.00' }],
  };
  expect(cashCloseCommand.safeParse(ok).success).toBe(true);
  expect(
    cashCloseCommand.safeParse({
      ...ok,
      counts: [
        { currency: 'MXN', counted: '1.00', reason: 'Faltante en conteo' },
        { currency: 'USD', counted: '0' },
      ],
    }).success,
  ).toBe(true);
  for (const bad of [
    { ...ok, expectedVersion: 0 },
    { ...ok, counts: [] },
    {
      ...ok,
      counts: [
        { currency: 'MXN', counted: '1.00' },
        { currency: 'MXN', counted: '2.00' },
      ],
    },
    { ...ok, counts: [{ currency: 'MXN', counted: '-1.00' }] },
    { ...ok, counts: [{ currency: 'MXN', counted: '1.001' }] },
    { ...ok, counts: [{ currency: 'MXN', counted: '1.00', reason: 'ab' }] },
    { ...ok, counts: [{ currency: 'MXN', counted: '1.00', extra: true }] },
    { ...ok, expected: '1250.00' },
  ])
    expect(cashCloseCommand.safeParse(bad).success).toBe(false);
});

test('database errors map to canonical codes without leaking messages', () => {
  const map = (code: string, message: string) =>
    cashSessionError({ code, message });
  expect(map('42501', 'cash_close_forbidden')).toBe('FORBIDDEN');
  expect(map('PT404', 'cash_session_not_found')).toBe('NOT_FOUND');
  expect(map('PT422', 'cash_close_reason_required')).toBe('VALIDATION_FAILED');
  expect(map('PT409', 'cash_idempotency_conflict')).toBe(
    'IDEMPOTENCY_CONFLICT',
  );
  expect(map('PT409', 'cash_version_conflict')).toBe('VERSION_CONFLICT');
  expect(map('PT409', 'cash_session_not_open')).toBe('INVALID_STATE');
  expect(map('PT409', 'cash_register_already_open')).toBe('INVALID_STATE');
  expect(map('XX000', 'boom')).toBe('DEPENDENCY_UNAVAILABLE');
});

function fake(rpc: (name: string, args: unknown) => unknown) {
  return {
    rpc: vi.fn(async (name: string, args: unknown) => rpc(name, args)),
  } as never;
}

test('open and close pass only validated parameters and check the result', async () => {
  const api = fake((name) =>
    name === 'open_cash_session'
      ? { data: { sessionId: id, status: 'open', version: '1' }, error: null }
      : {
          data: {
            sessionId: id,
            status: 'closed',
            version: '4',
            closures: [
              {
                currency: 'MXN',
                expected: '1250.00',
                counted: '1240.00',
                difference: '-10.00',
              },
            ],
          },
          error: null,
        },
  );
  const opened = await openCashSession(api, scope, id, {
    registerId: id,
    openingAmounts: { MXN: '500.00' },
  });
  expect(opened.data).toEqual({ sessionId: id, status: 'open', version: 1 });
  const closed = await closeCashSession(api, scope, id, id, {
    expectedVersion: 3,
    counts: [{ currency: 'MXN', counted: '1240.00', reason: 'Billete roto' }],
  });
  expect(closed.data?.closures[0]?.difference).toBe('-10.00');
  const rpc = (api as { rpc: ReturnType<typeof vi.fn> }).rpc;
  expect(rpc).toHaveBeenLastCalledWith('close_cash_session', {
    ...scope,
    p_cash_session_id: id,
    p_counts: [{ currency: 'MXN', counted: '1240.00', reason: 'Billete roto' }],
    p_expected_version: 3,
    p_operation_id: id,
  });
});

test('a close result for another session or a malformed body is unavailable', async () => {
  const other = '22222222-2222-4222-8222-222222222222';
  const mismatch = fake(() => ({
    data: { sessionId: other, status: 'closed', version: '2', closures: [] },
    error: null,
  }));
  const command = {
    expectedVersion: 1,
    counts: [{ currency: 'MXN' as const, counted: '1.00' }],
  };
  expect(await closeCashSession(mismatch, scope, id, id, command)).toEqual({
    error: 'DEPENDENCY_UNAVAILABLE',
  });
  const malformed = fake(() => ({ data: { status: 'closed' }, error: null }));
  expect(await closeCashSession(malformed, scope, id, id, command)).toEqual({
    error: 'DEPENDENCY_UNAVAILABLE',
  });
});

test('reading a shift adds the closure only once it is closed', async () => {
  const base = {
    sessionId: id,
    registerId: id,
    version: '2',
    businessDate: '2026-12-09',
    openedAt: '2026-12-09T10:00:00+00:00',
    balances: [{ currency: 'MXN', opening: '500.00', available: '400.00' }],
  };
  const open = fake(() => ({ data: { ...base, status: 'open' }, error: null }));
  expect((await readCashSession(open, scope, id)).data?.closures).toBeNull();
  const closed = fake((name) =>
    name === 'cash_session_state'
      ? { data: { ...base, status: 'closed' }, error: null }
      : {
          data: [
            {
              currency: 'MXN',
              expected: '400.00',
              counted: '400.00',
              difference: '0.00',
            },
          ],
          error: null,
        },
  );
  expect(
    (await readCashSession(closed, scope, id)).data?.closures,
  ).toHaveLength(1);
  const hidden = fake(() => ({ data: null, error: null }));
  expect(await readCashSession(hidden, scope, id)).toEqual({
    error: 'NOT_FOUND',
  });
});

test('the shift overview is validated before use', async () => {
  const good = fake(() => ({
    data: {
      canOpen: true,
      canClose: false,
      registers: [
        { registerId: id, code: 'CAJA-1', session: null },
        {
          registerId: id,
          code: 'CAJA-2',
          session: {
            sessionId: id,
            version: '2',
            openedAt: '2026-12-09T10:00:00+00:00',
            balances: [
              { currency: 'MXN', opening: '500.00', available: '400.00' },
            ],
          },
        },
      ],
    },
    error: null,
  }));
  expect((await readShiftOverview(good, scope)).data?.registers).toHaveLength(
    2,
  );
  const bad = fake(() => ({ data: { canOpen: 'yes' }, error: null }));
  expect(await readShiftOverview(bad, scope)).toEqual({
    error: 'DEPENDENCY_UNAVAILABLE',
  });
  const denied = fake(() => ({
    data: null,
    error: { code: '42501', message: 'cash_shift_forbidden' },
  }));
  expect(await readShiftOverview(denied, scope)).toEqual({
    error: 'FORBIDDEN',
  });
});
