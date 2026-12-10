import { expiryAlertsRoute } from '../../../../../lib/inventory-api';

export const dynamic = 'force-dynamic';

export async function GET(request: Request) {
  return expiryAlertsRoute(request);
}
