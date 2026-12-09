import { reconciliationRoute } from '../../../../lib/cash-reconciliation-api';

export const dynamic = 'force-dynamic';

export async function GET(request: Request) {
  return reconciliationRoute(request);
}
