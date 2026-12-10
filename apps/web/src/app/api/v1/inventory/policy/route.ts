import {
  inventoryCommandRoute,
  policyRoute,
} from '../../../../../lib/inventory-api';

export const dynamic = 'force-dynamic';

export async function GET(request: Request) {
  return policyRoute(request);
}

export async function POST(request: Request) {
  return inventoryCommandRoute(request, 'setStockPolicy', null);
}
