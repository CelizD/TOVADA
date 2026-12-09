import {
  inventoryCommandRoute,
  warehousesRoute,
} from '../../../../../lib/inventory-api';

export const dynamic = 'force-dynamic';

export async function POST(request: Request) {
  return inventoryCommandRoute(request, 'createWarehouse', null);
}

export async function GET(request: Request) {
  return warehousesRoute(request);
}
