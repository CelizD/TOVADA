import { z } from 'zod';
import { apiError } from './api-error';
import {
  exchangeRateCommand,
  readCurrentRates,
  recordExchangeRate,
} from './exchange-rate';
import { authorize, readJson, requestIdFor, success } from './orders-api';

const uuid = z.uuid().transform((id) => id.toLowerCase());

export async function recordRateRoute(request: Request) {
  const requestId = requestIdFor(request);
  const authorized = await authorize(request, requestId, 'finance.post', true);
  if (authorized instanceof Response) return authorized;
  const key = uuid.safeParse(request.headers.get('Idempotency-Key'));
  if (!key.success) return apiError('VALIDATION_FAILED', requestId);
  const raw = await readJson(request, requestId);
  if (raw.error) return raw.error;
  const body = exchangeRateCommand.safeParse(raw.data);
  if (!body.success) return apiError('VALIDATION_FAILED', requestId);
  const result = await recordExchangeRate(
    authorized.api,
    authorized.scope,
    key.data,
    body.data,
  );
  if (result.error) return apiError(result.error, requestId);
  return success(result.data, requestId, 201);
}

export async function currentRatesRoute(request: Request) {
  const requestId = requestIdFor(request);
  const authorized = await authorize(request, requestId, null, true);
  if (authorized instanceof Response) return authorized;
  const result = await readCurrentRates(authorized.api, authorized.scope);
  if (result.error) return apiError(result.error, requestId);
  return success(result.data, requestId);
}
