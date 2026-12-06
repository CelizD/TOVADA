export const errorCodes = [
  'MALFORMED_REQUEST',
  'AUTH_REQUIRED',
  'FORBIDDEN',
  'NOT_FOUND',
  'VERSION_CONFLICT',
  'IDEMPOTENCY_CONFLICT',
  'OPERATION_IN_PROGRESS',
  'STOCK_CONFLICT',
  'INVALID_STATE',
  'VALIDATION_FAILED',
  'REFUND_LIMIT',
  'APPROVAL_REQUIRED',
  'PRICE_CHANGED',
  'RATE_LIMITED',
  'DEPENDENCY_UNAVAILABLE',
  'PAYLOAD_TOO_LARGE',
  'UNSUPPORTED_MEDIA_TYPE',
] as const;
export type ErrorCode = (typeof errorCodes)[number];
export type ApiError = Readonly<{
  code: ErrorCode;
  message: string;
  requestId: string;
  fieldErrors: readonly { path: string; code: string }[];
}>;
export function isUuid(value: unknown): value is string {
  return (
    typeof value === 'string' &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(
      value,
    )
  );
}
export function isExpectedVersion(value: unknown): value is number {
  return typeof value === 'number' && Number.isSafeInteger(value) && value >= 0;
}
export type IdempotencyScope = Readonly<{
  tenantId: string;
  command: string;
  key: string;
  stableSubject?: string;
}>;
export type DomainEvent<T> = Readonly<{
  eventId: string;
  tenantId: string;
  type: string;
  schemaVersion: number;
  occurredAt: string;
  payload: T;
}>;
// Persistence, authorization and canonical hashing belong to transactional commands in later phases.
