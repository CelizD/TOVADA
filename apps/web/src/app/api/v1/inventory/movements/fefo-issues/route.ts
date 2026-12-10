import { inventoryCommandRoute } from '../../../../../../lib/inventory-api';

export const dynamic = 'force-dynamic';

export async function POST(request: Request) {
  return inventoryCommandRoute(request, 'issueStockFefo', null);
}
