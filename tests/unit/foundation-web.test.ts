import { test, expect } from 'vitest';
import { parseServerEnv } from '../../apps/web/src/lib/env';
import { apiError } from '../../apps/web/src/lib/api-error';
test('environment accepts production', () => expect(parseServerEnv({NODE_ENV:'production'}).NODE_ENV).toBe('production'));
test('environment rejects invalid mode', () => expect(() => parseServerEnv({NODE_ENV:'invalid'})).toThrow());
test('API error does not expose input', async () => { const response = apiError('DEPENDENCY_UNAVAILABLE'); expect(response.status).toBe(503); expect(response.headers.get('cache-control')).toBe('no-store'); expect(await response.json()).toMatchObject({code:'DEPENDENCY_UNAVAILABLE',fieldErrors:[]}); });
