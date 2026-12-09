import {
  inventoryCommandRoute,
  itemsRoute,
} from '../../../../../lib/inventory-api';

export const dynamic = 'force-dynamic';

export async function POST(request: Request) {
  return inventoryCommandRoute(request, 'createItem', null);
}

export async function GET(request: Request) {
  return itemsRoute(request);
}
