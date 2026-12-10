import {
  inventoryCommandRoute,
  recipeVersionRoute,
} from '../../../../../../../lib/inventory-api';

export const dynamic = 'force-dynamic';

export async function POST(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return inventoryCommandRoute(request, 'setRecipeDraft', (await params).id);
}

export async function GET(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return recipeVersionRoute(request, (await params).id);
}
