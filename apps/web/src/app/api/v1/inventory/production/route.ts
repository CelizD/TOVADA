import {
  inventoryCommandRoute,
  productionOrdersRoute,
} from '../../../../../lib/inventory-api';

export const dynamic = 'force-dynamic';

export async function POST(request: Request) {
  return inventoryCommandRoute(request, 'produce', null);
}

export async function GET(request: Request) {
  return productionOrdersRoute(request);
}
