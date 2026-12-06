import { parseServerEnv } from '../../../../lib/env';
import { apiError } from '../../../../lib/api-error';
export function GET() {
  try {
    parseServerEnv({ NODE_ENV: process.env.NODE_ENV });
  } catch {
    return apiError('DEPENDENCY_UNAVAILABLE');
  }
  return Response.json(
    { status: 'ok', scope: 'process', phase: '01' },
    { headers: { 'Cache-Control': 'no-store' } },
  );
}
