import { apiError } from './api-error';
import { authorize, readJson, requestIdFor, success } from './orders-api';
import {
  expireStaleRefunds,
  readRefundPolicies,
  refundPolicyCommand,
  setRefundPolicy,
} from './refund-policy';

export async function setPolicyRoute(request: Request) {
  const requestId = requestIdFor(request);
  const authorized = await authorize(
    request,
    requestId,
    'refunds.approve',
    true,
  );
  if (authorized instanceof Response) return authorized;
  const raw = await readJson(request, requestId);
  if (raw.error) return raw.error;
  const body = refundPolicyCommand.safeParse(raw.data);
  if (!body.success) return apiError('VALIDATION_FAILED', requestId);
  const result = await setRefundPolicy(
    authorized.api,
    authorized.scope,
    body.data,
  );
  if (result.error) return apiError(result.error, requestId);
  return success(result.data, requestId);
}

export async function currentPoliciesRoute(request: Request) {
  const requestId = requestIdFor(request);
  const authorized = await authorize(request, requestId, null, true);
  if (authorized instanceof Response) return authorized;
  const result = await readRefundPolicies(authorized.api, authorized.scope);
  if (result.error) return apiError(result.error, requestId);
  return success(result.data, requestId);
}

export async function expireRoute(request: Request) {
  const requestId = requestIdFor(request);
  const authorized = await authorize(request, requestId, null, true);
  if (authorized instanceof Response) return authorized;
  const result = await expireStaleRefunds(authorized.api, authorized.scope);
  if (result.error) return apiError(result.error, requestId);
  return success({ expired: result.data }, requestId);
}
