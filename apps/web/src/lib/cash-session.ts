import type { ErrorCode } from '@tavora/contracts';
import { z } from 'zod';
import type { activeAuth } from './auth';

type CashApi = ReturnType<
  NonNullable<Awaited<ReturnType<typeof activeAuth>>>['client']['schema']
>;
type Scope = { p_tenant_id: string; p_branch_id: string };

const uuid = z.uuid().transform((id) => id.toLowerCase());
const inMoney = z.string().regex(/^[0-9]{1,14}(?:\.[0-9]{1,2})?$/);
const outMoney = z.string().regex(/^[0-9]{1,14}\.[0-9]{2}$/);
const signedMoney = z.string().regex(/^-?[0-9]{1,14}\.[0-9]{2}$/);
const currency = z.enum(['MXN', 'USD']);
const revision = z
  .string()
  .regex(/^[1-9][0-9]{0,15}$/)
  .transform(Number)
  .pipe(z.number().int().positive().max(Number.MAX_SAFE_INTEGER));

export const cashOpenCommand = z.strictObject({
  registerId: uuid,
  openingAmounts: z
    .strictObject({ MXN: inMoney.optional(), USD: inMoney.optional() })
    .refine((amounts) => Object.keys(amounts).length > 0),
});
export const cashCloseCommand = z.strictObject({
  expectedVersion: z.number().int().positive().max(Number.MAX_SAFE_INTEGER),
  counts: z
    .strictObject({
      currency,
      counted: inMoney,
      reason: z.string().trim().min(3).max(240).optional(),
    })
    .array()
    .min(1)
    .max(2)
    .refine(
      (counts) =>
        new Set(counts.map((count) => count.currency)).size === counts.length,
    ),
});

const balance = z.object({
  currency,
  opening: outMoney,
  available: outMoney,
});
const opened = z.object({
  sessionId: z.uuid(),
  status: z.literal('open'),
  version: revision,
});
const closed = z.object({
  sessionId: z.uuid(),
  status: z.literal('closed'),
  version: revision,
  closures: z
    .object({
      currency,
      expected: outMoney,
      counted: outMoney,
      difference: signedMoney,
    })
    .array(),
});
const state = z.object({
  sessionId: z.uuid(),
  registerId: z.uuid(),
  status: z.enum(['open', 'closed']),
  version: revision,
  businessDate: z.string(),
  openedAt: z.string(),
  balances: balance.array().nullable(),
});
const closures = closed.shape.closures.nullable();
export const shiftOverview = z.object({
  canOpen: z.boolean(),
  canClose: z.boolean(),
  registers: z
    .object({
      registerId: z.uuid(),
      code: z.string().min(1),
      session: z
        .object({
          sessionId: z.uuid(),
          version: revision,
          openedAt: z.string(),
          balances: balance.array(),
        })
        .nullable(),
    })
    .array(),
});
export type ShiftOverview = z.infer<typeof shiftOverview>;

export function cashSessionError(error: {
  code: string;
  message: string;
}): ErrorCode {
  switch (error.code) {
    case '42501':
      return 'FORBIDDEN';
    case 'PT404':
      return 'NOT_FOUND';
    case 'PT422':
      return 'VALIDATION_FAILED';
    case 'PT409':
      switch (error.message) {
        case 'cash_idempotency_conflict':
          return 'IDEMPOTENCY_CONFLICT';
        case 'cash_version_conflict':
          return 'VERSION_CONFLICT';
        default:
          return 'INVALID_STATE';
      }
    default:
      return 'DEPENDENCY_UNAVAILABLE';
  }
}

const unavailable = { error: 'DEPENDENCY_UNAVAILABLE' as const };

export async function openCashSession(
  api: CashApi,
  scope: Scope,
  operationId: string,
  command: z.infer<typeof cashOpenCommand>,
) {
  const { data, error } = await api.rpc('open_cash_session', {
    ...scope,
    p_register_id: command.registerId,
    p_opening_amounts: command.openingAmounts,
    p_operation_id: operationId,
  });
  if (error) return { error: cashSessionError(error) };
  const parsed = opened.safeParse(data);
  return parsed.success ? { data: parsed.data } : unavailable;
}

export async function closeCashSession(
  api: CashApi,
  scope: Scope,
  sessionId: string,
  operationId: string,
  command: z.infer<typeof cashCloseCommand>,
) {
  const { data, error } = await api.rpc('close_cash_session', {
    ...scope,
    p_cash_session_id: sessionId,
    p_counts: command.counts,
    p_expected_version: command.expectedVersion,
    p_operation_id: operationId,
  });
  if (error) return { error: cashSessionError(error) };
  const parsed = closed.safeParse(data);
  if (!parsed.success || parsed.data.sessionId !== sessionId)
    return unavailable;
  return { data: parsed.data };
}

export async function readCashSession(
  api: CashApi,
  scope: Scope,
  sessionId: string,
) {
  const current = await api.rpc('cash_session_state', {
    ...scope,
    p_cash_session_id: sessionId,
  });
  if (current.error) return { error: cashSessionError(current.error) };
  if (current.data === null) return { error: 'NOT_FOUND' as const };
  const parsed = state.safeParse(current.data);
  if (!parsed.success || parsed.data.sessionId !== sessionId)
    return unavailable;
  let result: z.infer<typeof closures> = null;
  if (parsed.data.status === 'closed') {
    const closure = await api.rpc('cash_session_closure', {
      ...scope,
      p_cash_session_id: sessionId,
    });
    if (closure.error) return { error: cashSessionError(closure.error) };
    const list = closures.safeParse(closure.data);
    if (!list.success) return unavailable;
    result = list.data;
  }
  return { data: { ...parsed.data, closures: result } };
}

export async function readShiftOverview(api: CashApi, scope: Scope) {
  const { data, error } = await api.rpc('cash_shift_overview', scope);
  if (error) return { error: cashSessionError(error) };
  const parsed = shiftOverview.safeParse(data);
  return parsed.success ? { data: parsed.data } : unavailable;
}
