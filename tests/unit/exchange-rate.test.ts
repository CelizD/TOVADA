import { expect, test, vi } from 'vitest';
import {
  exchangeRateCommand,
  exchangeRateError,
  readCurrentRates,
  recordExchangeRate,
} from '../../apps/web/src/lib/exchange-rate';

const id = '11111111-1111-4111-8111-111111111111';
const scope = { p_tenant_id: id, p_branch_id: id };
const ok = {
  currency: 'USD',
  rate: '18.5',
  effectiveFrom: '2026-12-09T10:00:00.000Z',
  validUntil: '2026-12-12T10:00:00.000Z',
  source: 'Tasa del día',
};

test('rate command is strict, positive, decimal-exact and at most seven days', () => {
  expect(exchangeRateCommand.safeParse(ok).success).toBe(true);
  for (const bad of [
    { ...ok, rate: '0' },
    { ...ok, rate: '-1' },
    { ...ok, rate: 18.5 },
    { ...ok, rate: '18.12345678901' },
    { ...ok, currency: 'usd' },
    { ...ok, source: 'ab' },
    { ...ok, validUntil: '2026-12-09T10:00:00.000Z' },
    { ...ok, validUntil: '2026-12-17T10:00:00.000Z' },
    { ...ok, effectiveFrom: 'ayer' },
    { ...ok, branchId: id },
  ])
    expect(exchangeRateCommand.safeParse(bad).success).toBe(false);
});

test('database errors map to canonical codes', () => {
  const map = (code: string, message: string) =>
    exchangeRateError({ code, message });
  expect(map('42501', 'fx_forbidden')).toBe('FORBIDDEN');
  expect(map('PT422', 'fx_invalid')).toBe('VALIDATION_FAILED');
  expect(map('PT409', 'fx_idempotency_conflict')).toBe('IDEMPOTENCY_CONFLICT');
  expect(map('PT409', 'fx_overlap')).toBe('INVALID_STATE');
  expect(map('XX000', 'boom')).toBe('DEPENDENCY_UNAVAILABLE');
});

function fake(result: unknown) {
  return { rpc: vi.fn(async () => result) } as never;
}

test('recording passes validated parameters and checks the stored rate', async () => {
  const api = fake({
    data: {
      rateId: id,
      currency: 'USD',
      rate: '18.5000000000',
      effectiveFrom: ok.effectiveFrom,
      validUntil: ok.validUntil,
    },
    error: null,
  });
  const result = await recordExchangeRate(api, scope, id, ok);
  expect(result.data?.rate).toBe('18.5000000000');
  expect((api as { rpc: ReturnType<typeof vi.fn> }).rpc).toHaveBeenCalledWith(
    'record_exchange_rate',
    {
      ...scope,
      p_currency: 'USD',
      p_rate: '18.5',
      p_effective_from: ok.effectiveFrom,
      p_valid_until: ok.validUntil,
      p_source: 'Tasa del día',
      p_operation_id: id,
    },
  );
  const other = fake({
    data: {
      rateId: id,
      currency: 'EUR',
      rate: '20.0000000000',
      effectiveFrom: ok.effectiveFrom,
      validUntil: ok.validUntil,
    },
    error: null,
  });
  expect(await recordExchangeRate(other, scope, id, ok)).toEqual({
    error: 'DEPENDENCY_UNAVAILABLE',
  });
});

test('current rates are validated before use', async () => {
  const good = fake({
    data: [
      {
        currency: 'USD',
        rate: '18.5000000000',
        effectiveFrom: ok.effectiveFrom,
        validUntil: ok.validUntil,
        source: 'Tasa del día',
      },
    ],
    error: null,
  });
  expect((await readCurrentRates(good, scope)).data).toHaveLength(1);
  expect(
    await readCurrentRates(fake({ data: 'x', error: null }), scope),
  ).toEqual({
    error: 'DEPENDENCY_UNAVAILABLE',
  });
  expect(
    await readCurrentRates(
      fake({ data: null, error: { code: '42501', message: 'fx_forbidden' } }),
      scope,
    ),
  ).toEqual({ error: 'FORBIDDEN' });
});
