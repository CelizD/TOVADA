import { apiError } from './api-error';
import {
  closePolicyCommand,
  readCashReconciliation,
  readCloseReasonPolicies,
  setCloseReasonPolicy,
} from './cash-reconciliation';
import { authorize, readJson, requestIdFor, success } from './orders-api';

export async function setClosePolicyRoute(request: Request) {
  const requestId = requestIdFor(request);
  const authorized = await authorize(request, requestId, 'finance.post', true);
  if (authorized instanceof Response) return authorized;
  const raw = await readJson(request, requestId);
  if (raw.error) return raw.error;
  const body = closePolicyCommand.safeParse(raw.data);
  if (!body.success) return apiError('VALIDATION_FAILED', requestId);
  const result = await setCloseReasonPolicy(
    authorized.api,
    authorized.scope,
    body.data,
  );
  if (result.error) return apiError(result.error, requestId);
  return success(result.data, requestId);
}

export async function closePoliciesRoute(request: Request) {
  const requestId = requestIdFor(request);
  const authorized = await authorize(request, requestId, null, true);
  if (authorized instanceof Response) return authorized;
  const result = await readCloseReasonPolicies(
    authorized.api,
    authorized.scope,
  );
  if (result.error) return apiError(result.error, requestId);
  return success(result.data, requestId);
}

export async function reconciliationRoute(request: Request) {
  const requestId = requestIdFor(request);
  const authorized = await authorize(request, requestId, null, true);
  if (authorized instanceof Response) return authorized;
  const result = await readCashReconciliation(authorized.api, authorized.scope);
  if (result.error) return apiError(result.error, requestId);
  return success(result.data, requestId);
}
