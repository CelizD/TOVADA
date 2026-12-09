import type { ErrorCode } from '@tavora/contracts';
import { z } from 'zod';
import type { activeAuth } from './auth';

type FinanceApi = ReturnType<
  NonNullable<Awaited<ReturnType<typeof activeAuth>>>['client']['schema']
>;
type Scope = { p_tenant_id: string; p_branch_id: string };

const time = z.iso.datetime({ offset: true });

export const exchangeRateCommand = z
  .strictObject({
    currency: z.string().regex(/^[A-Z]{3}$/),
    rate: z.string().regex(/^[0-9]{1,10}(?:\.[0-9]{1,10})?$/),
    effectiveFrom: time,
    validUntil: time,
    source: z.string().trim().min(3).max(80),
  })
  .refine(
    (value) =>
      Date.parse(value.validUntil) > Date.parse(value.effectiveFrom) &&
      Date.parse(value.validUntil) - Date.parse(value.effectiveFrom) <=
        7 * 24 * 3600 * 1000 &&
      Number(value.rate) > 0,
  );

const stored = z.object({
  rateId: z.uuid(),
  currency: z.string().regex(/^[A-Z]{3}$/),
  rate: z.string().regex(/^[0-9]{1,10}\.[0-9]{1,10}$/),
  effectiveFrom: time,
  validUntil: time,
});
const current = z
  .object({
    currency: z.string().regex(/^[A-Z]{3}$/),
    rate: z.string().regex(/^[0-9]{1,10}\.[0-9]{1,10}$/),
    effectiveFrom: time,
    validUntil: time,
    source: z.string(),
  })
  .array();
export type CurrentRates = z.infer<typeof current>;

export function exchangeRateError(error: {
  code: string;
  message: string;
}): ErrorCode {
  switch (error.code) {
    case '42501':
      return 'FORBIDDEN';
    case 'PT422':
      return 'VALIDATION_FAILED';
    case 'PT409':
      return error.message === 'fx_idempotency_conflict'
        ? 'IDEMPOTENCY_CONFLICT'
        : 'INVALID_STATE';
    default:
      return 'DEPENDENCY_UNAVAILABLE';
  }
}

const unavailable = { error: 'DEPENDENCY_UNAVAILABLE' as const };

export async function recordExchangeRate(
  api: FinanceApi,
  scope: Scope,
  operationId: string,
  command: z.infer<typeof exchangeRateCommand>,
) {
  const { data, error } = await api.rpc('record_exchange_rate', {
    ...scope,
    p_currency: command.currency,
    p_rate: command.rate,
    p_effective_from: command.effectiveFrom,
    p_valid_until: command.validUntil,
    p_source: command.source,
    p_operation_id: operationId,
  });
  if (error) return { error: exchangeRateError(error) };
  const parsed = stored.safeParse(data);
  if (!parsed.success || parsed.data.currency !== command.currency)
    return unavailable;
  return { data: parsed.data };
}

export async function readCurrentRates(api: FinanceApi, scope: Scope) {
  const { data, error } = await api.rpc('current_exchange_rates', scope);
  if (error) return { error: exchangeRateError(error) };
  const parsed = current.safeParse(data);
  return parsed.success ? { data: parsed.data } : unavailable;
}
