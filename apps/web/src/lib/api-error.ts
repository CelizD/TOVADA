import type { ApiError, ErrorCode } from '@tavora/contracts';
const statuses: Record<ErrorCode, number> = {
  MALFORMED_REQUEST: 400,
  AUTH_REQUIRED: 401,
  FORBIDDEN: 403,
  NOT_FOUND: 404,
  VERSION_CONFLICT: 409,
  IDEMPOTENCY_CONFLICT: 409,
  OPERATION_IN_PROGRESS: 409,
  STOCK_CONFLICT: 409,
  INVALID_STATE: 409,
  VALIDATION_FAILED: 422,
  REFUND_LIMIT: 422,
  APPROVAL_REQUIRED: 403,
  PRICE_CHANGED: 409,
  RATE_LIMITED: 429,
  DEPENDENCY_UNAVAILABLE: 503,
  PAYLOAD_TOO_LARGE: 413,
  UNSUPPORTED_MEDIA_TYPE: 415,
};
export function apiError(
  code: ErrorCode,
  requestId: string = crypto.randomUUID(),
) {
  const body: ApiError = {
    code,
    requestId,
    message:
      code === 'DEPENDENCY_UNAVAILABLE'
        ? 'Servicio no disponible'
        : 'No se pudo completar la solicitud',
    fieldErrors: [],
  };
  return Response.json(body, {
    status: statuses[code],
    headers: { 'Cache-Control': 'no-store', 'X-Request-Id': requestId },
  });
}
