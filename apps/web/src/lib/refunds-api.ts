import { z } from 'zod';
import { apiError } from './api-error';
import { authorize, readJson, requestIdFor, success } from './orders-api';
import {
  cancelRefund,
  decideRefund,
  executeRefund,
  readRefund,
  refundCancelCommand,
  refundDecisionCommand,
  refundExecuteCommand,
  refundRequestCommand,
  requestRefund,
} from './order-refund';

const uuid = z.uuid().transform((id) => id.toLowerCase());

type Permission = 'refunds.request' | 'refunds.approve' | 'refunds.execute';

async function command<T>(
  request: Request,
  rawId: string,
  permission: Permission,
  schema: z.ZodType<T>,
  run: (
    ctx: NonNullable<Exclude<Awaited<ReturnType<typeof authorize>>, Response>>,
    id: string,
    key: string,
    body: T,
  ) => Promise<{ data?: unknown; error?: Parameters<typeof apiError>[0] }>,
  status: number,
) {
  const requestId = requestIdFor(request);
  const id = uuid.safeParse(rawId);
  if (!id.success) return apiError('NOT_FOUND', requestId);
  const authorized = await authorize(request, requestId, permission, true);
  if (authorized instanceof Response) return authorized;
  const key = uuid.safeParse(request.headers.get('Idempotency-Key'));
  if (!key.success) return apiError('VALIDATION_FAILED', requestId);
  const raw = await readJson(request, requestId);
  if (raw.error) return raw.error;
  const body = schema.safeParse(raw.data);
  if (!body.success) return apiError('VALIDATION_FAILED', requestId);
  const result = await run(authorized, id.data, key.data, body.data);
  if (result.error) return apiError(result.error, requestId);
  return success(result.data, requestId, status);
}

export function createRefund(request: Request, paymentId: string) {
  return command(
    request,
    paymentId,
    'refunds.request',
    refundRequestCommand,
    (a, id, key, body) => requestRefund(a.api, a.scope, id, key, body),
    201,
  );
}

export function decideRefundRoute(request: Request, refundId: string) {
  return command(
    request,
    refundId,
    'refunds.approve',
    refundDecisionCommand,
    (a, id, key, body) => decideRefund(a.api, a.scope, id, key, body),
    200,
  );
}

export function executeRefundRoute(request: Request, refundId: string) {
  return command(
    request,
    refundId,
    'refunds.execute',
    refundExecuteCommand,
    (a, id, key, body) => executeRefund(a.api, a.scope, id, key, body),
    200,
  );
}

export function cancelRefundRoute(request: Request, refundId: string) {
  return command(
    request,
    refundId,
    'refunds.request',
    refundCancelCommand,
    (a, id, key, body) => cancelRefund(a.api, a.scope, id, key, body),
    200,
  );
}

export async function refundDetail(request: Request, rawId: string) {
  const requestId = requestIdFor(request);
  const id = uuid.safeParse(rawId);
  if (!id.success) return apiError('NOT_FOUND', requestId);
  const authorized = await authorize(request, requestId, null, true);
  if (authorized instanceof Response) return authorized;
  const result = await readRefund(authorized.api, authorized.scope, id.data);
  if (result.error) return apiError(result.error, requestId);
  return success(result.data, requestId);
}
