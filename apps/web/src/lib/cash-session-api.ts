import { z } from 'zod';
import { apiError } from './api-error';
import {
  cashCloseCommand,
  cashOpenCommand,
  closeCashSession,
  openCashSession,
  readCashSession,
} from './cash-session';
import { authorize, readJson, requestIdFor, success } from './orders-api';

const uuid = z.uuid().transform((id) => id.toLowerCase());

export async function openShiftRoute(request: Request) {
  const requestId = requestIdFor(request);
  const authorized = await authorize(request, requestId, 'cash.open', true);
  if (authorized instanceof Response) return authorized;
  const key = uuid.safeParse(request.headers.get('Idempotency-Key'));
  if (!key.success) return apiError('VALIDATION_FAILED', requestId);
  const raw = await readJson(request, requestId);
  if (raw.error) return raw.error;
  const body = cashOpenCommand.safeParse(raw.data);
  if (!body.success) return apiError('VALIDATION_FAILED', requestId);
  const result = await openCashSession(
    authorized.api,
    authorized.scope,
    key.data,
    body.data,
  );
  if (result.error) return apiError(result.error, requestId);
  return success(result.data, requestId, 201);
}

export async function closeShiftRoute(request: Request, rawId: string) {
  const requestId = requestIdFor(request);
  const id = uuid.safeParse(rawId);
  if (!id.success) return apiError('NOT_FOUND', requestId);
  const authorized = await authorize(request, requestId, 'cash.close', true);
  if (authorized instanceof Response) return authorized;
  const key = uuid.safeParse(request.headers.get('Idempotency-Key'));
  if (!key.success) return apiError('VALIDATION_FAILED', requestId);
  const raw = await readJson(request, requestId);
  if (raw.error) return raw.error;
  const body = cashCloseCommand.safeParse(raw.data);
  if (!body.success) return apiError('VALIDATION_FAILED', requestId);
  const result = await closeCashSession(
    authorized.api,
    authorized.scope,
    id.data,
    key.data,
    body.data,
  );
  if (result.error) return apiError(result.error, requestId);
  return success(result.data, requestId);
}

export async function shiftDetail(request: Request, rawId: string) {
  const requestId = requestIdFor(request);
  const id = uuid.safeParse(rawId);
  if (!id.success) return apiError('NOT_FOUND', requestId);
  const authorized = await authorize(request, requestId, null, true);
  if (authorized instanceof Response) return authorized;
  const result = await readCashSession(
    authorized.api,
    authorized.scope,
    id.data,
  );
  if (result.error) return apiError(result.error, requestId);
  return success(result.data, requestId);
}
