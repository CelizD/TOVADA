import {
  adjustmentsRoute,
  inventoryCommandRoute,
} from '../../../../../lib/inventory-api';

export const dynamic = 'force-dynamic';

export async function GET(request: Request) {
  return adjustmentsRoute(request);
}

export async function POST(request: Request) {
  return inventoryCommandRoute(request, 'requestAdjustment', null);
}
