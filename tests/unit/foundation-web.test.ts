import { errorCodes } from '../../packages/contracts/src/index';
import { test, expect } from 'vitest';
import { parseServerEnv } from '../../apps/web/src/lib/env';
import { apiError } from '../../apps/web/src/lib/api-error';
test('environment accepts production', () =>
  expect(parseServerEnv({ NODE_ENV: 'production' }).NODE_ENV).toBe(
    'production',
  ));
test('environment rejects invalid mode', () =>
  expect(() => parseServerEnv({ NODE_ENV: 'invalid' })).toThrow());
test('API error does not expose input', async () => {
  const response = apiError('DEPENDENCY_UNAVAILABLE');
  expect(response.status).toBe(503);
  expect(response.headers.get('cache-control')).toBe('no-store');
  expect(await response.json()).toMatchObject({
    code: 'DEPENDENCY_UNAVAILABLE',
    fieldErrors: [],
  });
});

const expectedStatuses = [
  400, 401, 403, 404, 409, 409, 409, 409, 409, 422, 422, 403, 409, 429, 503,
  413, 415,
];
test.each(
  errorCodes.map((code, index) => ({ code, status: expectedStatuses[index] })),
)('API error $code maps to $status', async ({ code, status }) => {
  const requestId = '550e8400-e29b-41d4-a716-446655440000';
  const response = apiError(code, requestId);
  expect(response.status).toBe(status);
  expect(response.headers.get('x-request-id')).toBe(requestId);
  expect(response.headers.get('cache-control')).toBe('no-store');
  expect(await response.json()).toEqual({
    code,
    requestId,
    message:
      code === 'DEPENDENCY_UNAVAILABLE'
        ? 'Servicio no disponible'
        : 'No se pudo completar la solicitud',
    fieldErrors: [],
  });
});
