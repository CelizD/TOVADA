import {
  inventoryCommandRoute,
  recipesRoute,
} from '../../../../../lib/inventory-api';

export const dynamic = 'force-dynamic';

export async function POST(request: Request) {
  return inventoryCommandRoute(request, 'createRecipe', null);
}

export async function GET(request: Request) {
  return recipesRoute(request);
}
