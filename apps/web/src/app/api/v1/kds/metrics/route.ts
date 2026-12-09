import { kdsMetricsRoute } from '../../../../../lib/kds-api';

export const dynamic = 'force-dynamic';

export async function GET(request: Request) {
  return kdsMetricsRoute(request);
}
