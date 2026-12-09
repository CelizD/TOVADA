import {
  inventoryCommandRoute,
  balancesRoute,
} from '../../../../../lib/inventory-api';

export const dynamic = 'force-dynamic';

export async function POST(request: Request) {
  return inventoryCommandRoute(request, 'openBalance', null);
}

export async function GET(request: Request) {
  return balancesRoute(request);
}
